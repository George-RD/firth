#!/usr/bin/env python3
"""Make what the sessions of one part of the trial need.  make.py PART.json OUT

PART.json says what the part is; `parts/` has one for each part to come. A value that is null there is not settled yet, and then
nothing is made. All paths are absolute. The members:

    name          of the part; the plan's session, and the end of the names of its two branches
    set           the directory that holds every file of the manifest, under any name (they are found by their hash)
    manifest      the manifest of the part's set, as `sha256sum` writes it
    names         a file with every name that a task has had, one on each line; what follows an empty line are ordinary words
    names_of      more such names: the directories whose entries are tasks, of parts to come
    langs         `firth`, `python` or both; with both, each whole round holds every task once in each language, in random order
    model, per_cell, at_once, seed
    numbers       (not for a pool) the table of the tasks' numbers, names and shapes. It goes with the set to the scoring session alone
    pool          true, with `clears`: the most samples that may pass; or false, with `headroom_missed`: was the last pool missed?
    tools         the commit of the language: the tools, the library and the documents of the Firth prompt
    scripts       the commit of `eval/s7`
    authors       the commit in which the authors start, on `claude/r8-authors`
    keys          the keys of the parts before, which this part must not share

OUT gets kit/ (nothing hidden in it), set/ (the files of the manifest), repo/ with the first commits of the part's two branches,
driver-prompt.md, scoring-prompt.md and pins.txt. The key is new: a driver that had an earlier one could open the hidden cases that
are public already. A key that is in OUT is kept. Nothing is pushed."""
import csv
import hashlib
import json
import os
import random
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

HERE, FIRTH = Path(__file__).resolve().parent, Path(os.environ.get("R8_FIRTH", "/home/user/firth"))
SEAL = Path(os.environ.get("R8_SEAL", HERE.parent / "kit/seal.py"))
PART, OUT = json.loads(Path(sys.argv[1]).read_text()), Path(sys.argv[2]).resolve()
MEMBERS = "name set manifest names names_of langs model per_cell at_once seed pool tools scripts authors keys".split()
if open_ := [k for k in [*MEMBERS, *(["clears"] if PART.get("pool") else ["headroom_missed", "numbers"])] if PART.get(k) is None or isinstance(PART[k], list) and None in PART[k]]:
    sys.exit(f"{sys.argv[1]}: not settled yet: {', '.join(open_)}")
NAME, LANGS, MODEL, TOOLS, SCRIPTS, AUTHORS = (PART[k] for k in ("name", "langs", "model", "tools", "scripts", "authors"))
BRANCH, SET_BRANCH = f"claude/r8-run-{NAME}", f"claude/r8-set-{NAME}"
HAIKU = "claude-haiku-4-5-20251001"
EFFORT = None if MODEL == HAIKU else "medium"
MEMORY_LIMIT = "645a7b7"  # the first commit whose VM says that it met the machine's limit
sys.dont_write_bytecode = True
sys.path.insert(0, str(SEAL.parent))
import seal  # noqa: E402

TRAILER = """Co-Authored-By: Claude Opus 5.6 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01WyVb4QdvyBkAceWXyZxT9K"""
KNOWN = """attachment:credential_org
attachment:date
attachment:environment
attachment:hook_non_blocking_error
attachment:mcp_instructions_delta
attachment:model
attachment:prompt_snapshot
attachment:read_truncation_notice
attachment:remote_session_change
attachment:session_context
attachment:total_tokens_reminder
background-note
event:data-flow-records
handback-enforce
interrupted
nudge
output-limit
system-reminder
"""


def git(*args, cwd=FIRTH) -> str:
    return subprocess.run(["git", *map(str, args)], cwd=cwd, check=True, capture_output=True, text=True).stdout.strip()


def sha(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def need(ok, text: str) -> None:
    if not ok:
        sys.exit(f"make.py: {text}")


def files_of_the_set(out: Path) -> list[str]:
    """Every file of the manifest under its name there, found by its hash. The tasks' names."""
    manifest = Path(PART["manifest"])
    have = {sha(f.read_bytes()): f for f in Path(PART["set"]).rglob("*") if f.is_file()}
    for line in manifest.read_text().splitlines():
        want, name = line.split("  ")
        need(want in have, f"no file of the set has the SHA-256 {want}")
        (out / name).parent.mkdir(parents=True, exist_ok=True)
        shutil.copy(have[want], out / name)
    shutil.copy(manifest, out / "MANIFEST.sha256")
    tasks = sorted(p for p in (out / "eval/s7/programs/tasks").iterdir())
    need(all((t / "hidden.cases.json").is_file() for t in tasks), "a task of the set has no hidden cases, so it could not be scored")
    return [t.name for t in tasks]


def names(documents: str) -> tuple[list[str], list[str]]:
    """Every name there has been or will be. One that the repository's own texts use, or a Firth prompt beside its task, is an
    ordinary word: every author's log would hold it."""
    coined, _, ordinary = Path(PART["names"]).read_text().partition("\n\n")
    coined, ordinary = set(coined.split()), set(ordinary.split())
    for name in {p.name for d in PART["names_of"] for p in Path(d).iterdir()} | coined:
        used = subprocess.run(["git", "grep", "-qiw", name, TOOLS, "--", "*.md"], cwd=FIRTH).returncode == 0
        used |= bool(re.search(rf"(?<![A-Za-z]){re.escape(name)}(?![A-Za-z])", documents, re.I))
        coined.discard(name)
        (ordinary if used or name in ordinary else coined).add(name)
    return sorted(coined), sorted(ordinary)


def main() -> None:
    need(not set(LANGS) - {"firth", "python"} and LANGS, "langs holds `firth`, `python` or both")
    if "firth" in LANGS:
        need(not subprocess.run(["git", "merge-base", "--is-ancestor", MEMORY_LIMIT, TOOLS], cwd=FIRTH).returncode,
             f"the tools must be of {MEMORY_LIMIT} or later, which says when a program met the machine's memory limit")
    for branch in (BRANCH, SET_BRANCH):
        need(subprocess.run(["git", "rev-parse", "-q", "--verify", f"refs/remotes/origin/{branch}"], cwd=FIRTH, capture_output=True).returncode,
             f"{branch} is there already: a part is run once")
    kit, whole, repo, key = OUT / "kit", OUT / "set", OUT / "repo", OUT / "key"
    OUT.mkdir(parents=True, exist_ok=True)
    for d in (kit, whole, repo):
        shutil.rmtree(d, ignore_errors=True)
    tasks = files_of_the_set(whole)
    if not PART["pool"]:
        table = json.loads(Path(PART["numbers"]).read_text())
        need(sorted(t["name"] for t in table.values()) == sorted(tasks) and all(t["shape"] for t in table.values()), "the table of numbers has not the tasks of the set, each with its shape")
        shutil.copy(PART["numbers"], whole / "numbers.json")
    # The kit
    (kit / "prompts").mkdir(parents=True)
    for t in tasks:
        (kit / "tasks" / t).mkdir(parents=True)
        for name in ("SPEC.md", "visible.cases.json"):
            shutil.copy(whole / "eval/s7/programs/tasks" / t / name, kit / "tasks" / t / name)
    order, dice = [], random.Random(int(PART["seed"]))
    for _ in range(PART["per_cell"]):  # whole rounds, so that a session lost half-way leaves whole ones, with as many of each language
        again = [(t, lang) for t in tasks for lang in sorted(LANGS)]
        dice.shuffle(again)
        order += again
    size = PART.get("part", 0)
    for at in range(0, len(order), size or len(order)):
        some = [lang for _, lang in order[at:at + (size or len(order))]]
        need(not size or len(some) == size and len({some.count(lang) for lang in LANGS}) == 1, "a part must hold both languages in equal number, and the plan whole parts")
    with (kit / "plan.tsv").open("w", newline="") as f:
        out = csv.writer(f, delimiter="\t", lineterminator="\n")
        out.writerow(("sample", "task", "lang", "model", "session", "status", "cause"))
        out.writerows((f"r8-{n:03}", t, lang, MODEL, f"{NAME}-{(n - 1) // size + 1}" if size else NAME, "", "") for n, (t, lang) in enumerate(order, 1))
    (kit / "run.json").write_text(json.dumps({"branch": BRANCH, "model": MODEL, "effort": EFFORT, "pool": PART["pool"],
                                              "at_once": PART["at_once"], "part": PART.get("part", 0)}, indent=1) + "\n")
    (kit / "known.txt").write_text(KNOWN)
    shutil.copy(SEAL, kit / "seal.py")
    shutil.copy(HERE / "kit/drive.py", kit)
    shutil.copy(HERE / "kit/outcome.py", kit)
    with tempfile.TemporaryDirectory() as d:
        for commit, paths in ((SCRIPTS, ["eval/s7"]), (TOOLS, ["docs", "stdlib", "examples/programs"])):
            tar = subprocess.run(["git", "archive", commit, *paths], cwd=FIRTH, check=True, capture_output=True).stdout
            subprocess.run(["tar", "-x", "-C", d], input=tar, check=True)
        sys.path[:0] = [f"{d}/eval/s7", f"{d}/eval/s7/programs"]
        import context_seen
        import programs
        need(hasattr(programs, "tells_a_language") and hasattr(context_seen, "background_note"),
             f"{SCRIPTS} is from before the harness's field and its note were known (todo.r8-extract-gaps): every sample would need a ruling")
        written = {(t, lang): programs.prompt(kit / "tasks" / t, lang, Path(d)) for t in tasks for lang in LANGS}
        coined, ordinary = names("\n".join(text.partition("\n# Documents\n")[2].rpartition("\n# What to do, again\n")[0] for text in written.values()))
    (kit / "names.txt").write_text("\n".join(coined) + "\n\n" + "\n".join(ordinary) + "\n")
    for (t, lang), text in written.items():
        (kit / f"prompts/{t}-{lang}.md").write_text(text)
        others = "|".join(map(re.escape, set(coined) - {t}))
        need(not others or not re.search(rf"(?<![A-Za-z])(?:{others})(?![A-Za-z])", re.sub(rf"(?<![A-Za-z]){re.escape(t)}(?![A-Za-z])", "", text, flags=re.I), re.I),
             "the page of a task holds the name of another one, which would stop the run at each of its authors")
    need(not [p for p in kit.rglob("*") if "hidden" in p.name or "reference" in p.name or p.name in ("main.py", "reader.md")], "the kit holds what is hidden")
    if not key.exists():
        key.touch(0o600)
        key.write_text(os.urandom(32).hex() + "\n")
    need(all(key.read_text().strip() != Path(k).read_text().strip() for k in PART["keys"]), "the key is one of an earlier part")
    # The branches. The authors' stays as it is, so that every part starts its authors in the same way.
    git("init", "-q", repo)
    for name in ("user.name", "user.email"):
        git("config", name, git("config", name), cwd=repo)
    git("fetch", "-q", FIRTH, AUTHORS, cwd=repo)
    git("branch", "claude/r8-authors", "FETCH_HEAD", cwd=repo)
    at = git("rev-parse", "claude/r8-authors", cwd=repo)
    need(git("ls-tree", "-r", "--name-only", at, cwd=repo).split() == [".claude/agents/s7-harder-author.md", ".claude/settings.json", "lean-toolchain"],
         "the authors' commit holds other files than the agent, the settings and `lean-toolchain`")
    agent = git("show", f"{at}:.claude/agents/s7-harder-author.md", cwd=repo)
    need(re.findall(r"^(?:model|effort): .*$", agent, re.M) == [f"model: {MODEL}", *([f"effort: {EFFORT}"] if EFFORT else [])],
         f"the agent of the authors' commit is not {MODEL} with effort {EFFORT}")
    need(json.loads(git("show", f"{at}:.claude/settings.json", cwd=repo)) == {"env": {"CLAUDE_CODE_DISABLE_ADVISOR_TOOL": "1"}}, "the authors' settings are others")
    prompts = "".join(f"{sha(p.read_bytes())}  {p.name}\n" for p in sorted((kit / "prompts").iterdir()))
    pins = {"AUTHORS": at, "KEY": key.read_text().strip(), "TOOLS": git("rev-parse", TOOLS), "SCRIPTS": git("rev-parse", SCRIPTS),
            "MANIFEST": sha((whole / "MANIFEST.sha256").read_bytes()), "PLAN": sha((kit / "plan.tsv").read_bytes()), "PROMPTS": sha(prompts.encode()),
            "BRANCH": BRANCH, "SAMPLES": str(len(order)), "PER_CELL": str(PART["per_cell"]), "SET_BRANCH": SET_BRANCH, "MODEL": MODEL, "AT_ONCE": str(PART["at_once"]),
            "CLEARS": str(PART["clears"] if PART["pool"] else -1), "POOL": "--pool" if PART["pool"] else "",
            "HEADROOM": "" if PART["pool"] or not PART["headroom_missed"] else "--headroom-missed",
            "COMMANDS": "openssl git python3 unshare" + (" lake cargo" if "firth" in LANGS else "")}

    def filled(name: str, but: tuple = ()) -> str:
        text = (HERE / f"{name}.template.md").read_text()
        if but:
            text = text[:text.index(but[0])] + text[text.index(but[1]):]
        for pin, value in pins.items():
            text = text.replace(f"@{pin}@", value)
        need(not (left := re.findall("@[A-Z_]+@", text)), f"{name} has pins that nothing fills: {left}")
        return text
    # The steps for a driver whose conversation was summarised: without the key, and without the two steps that hold it or the kit's own hash.
    steps = filled("driver-prompt", ("# Step 1.", "# Step 3."))
    need(pins["KEY"] not in steps, "the steps in the kit hold the key")
    (kit / "steps.md").write_text(steps)
    for branch, name, source, pin in ((BRANCH, "kit-1", kit, "KIT"), (SET_BRANCH, "set-1", whole, "SET")):
        git("checkout", "-q", "--orphan", branch, cwd=repo)
        git("rm", "-rqf", "--ignore-unmatch", ".", cwd=repo)
        seal.put(key, repo, name, source, None)
        git("commit", "-q", "--amend", "-m", git("log", "-1", "--format=%B", cwd=repo) + f"\n\n{TRAILER}", cwd=repo)
        pins[pin] = sha(seal.cipher(key, (repo / f"{name}.enc").read_bytes(), "-d"))
        pins[f"{pin}_COMMIT"] = git("rev-parse", "HEAD", cwd=repo)
    for name in ("driver-prompt", "scoring-prompt"):
        (OUT / f"{name}.md").touch(0o600)
        (OUT / f"{name}.md").write_text(filled(name))
    (OUT / "pins.txt").write_text("".join(f"{k}\t{v}\n" for k, v in sorted(pins.items()) if k != "KEY"))
    print((OUT / "pins.txt").read_text())
    for lang in sorted(LANGS):
        sizes = [len(text) for (_, l), text in written.items() if l == lang]
        print(f"{lang}: {sum(l == lang for _, l in order)} samples of {len(tasks)} tasks; prompts of {min(sizes)} to {max(sizes)} characters")


main()
