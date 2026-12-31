#!/usr/bin/env python3
"""The pins of a part for its dated addition to the pre-registration, taken from the files and commits themselves.  fill.py OUT [REF]

OUT is what make.py made. SCRIPTS and TOOLS must be commits of REF (origin/main), or nothing is printed. The words around the
table are written by a person. Under it stands what the published plan does not say yet about known items, which that person has to
name too. The key is not read."""
import hashlib
import os
import re
import subprocess
import sys
from pathlib import Path

OUT, REF = Path(sys.argv[1]).resolve(), (sys.argv[2:] or ["origin/main"])[0]
FIRTH = os.environ.get("R8_FIRTH", "/home/user/firth")
sha = lambda data: hashlib.sha256(data).hexdigest()
pins = dict(line.split("\t") for line in (OUT / "pins.txt").read_text().splitlines())


def need(ok, text: str) -> None:
    if not ok:
        sys.exit(f"fill.py: {text}")


for pin in ("SCRIPTS", "TOOLS"):
    need(not subprocess.run(["git", "merge-base", "--is-ancestor", pins[pin], REF], cwd=FIRTH).returncode, f"{pin} {pins[pin]} is no commit of {REF}")
need(pins["PLAN"] == sha((OUT / "kit/plan.tsv").read_bytes()), "the plan is another")
need(pins["MANIFEST"] == sha((OUT / "set/MANIFEST.sha256").read_bytes()), "the manifest is another")
need(pins["PROMPTS"] == sha("".join(f"{sha(p.read_bytes())}  {p.name}\n" for p in sorted((OUT / "kit/prompts").iterdir())).encode()), "the prompts are others")
subprocess.run(["sha256sum", "-c", "--quiet", "MANIFEST.sha256"], cwd=OUT / "set", check=True)
for branch, pin in ((pins["BRANCH"], "KIT_COMMIT"), (pins["SET_BRANCH"], "SET_COMMIT")):
    at = subprocess.run(["git", "rev-parse", branch], cwd=OUT / "repo", capture_output=True, text=True).stdout.strip()
    need(at == pins[pin], f"{branch} is not at {pins[pin]}")
plan = subprocess.run(["git", "show", f"{REF}:eval/s7/programs/pre-registration.md"], cwd=FIRTH, check=True, capture_output=True, text=True).stdout
table = plan.partition("**Known injected items.**")[2].partition("**An item that names a language")[0]
published = {name for line in table.splitlines() if line.startswith("| `") for name in re.findall("`([^`]+)`", line.split(" | ")[0])}
need(published, f"no table of known items in the pre-registration of {REF}")
known = set((OUT / "kit/known.txt").read_text().split())
print(f"""| What | Pin |
| --- | --- |
| Specifications, cases and references | sha256 of the manifest: `{pins['MANIFEST']}` |
| The order, languages and numbers of the {pins['SAMPLES']} samples | sha256 of the plan: `{pins['PLAN']}` |
| The prompts | sha256 of their list, as `sha256sum *` prints it in the kit's `prompts/`: `{pins['PROMPTS']}` |
| The language, its tools, its library and the documents of the Firth prompt | commit `{pins['TOOLS']}` |
| Runner, audit, context scan and analysis | commit `{pins['SCRIPTS']}` |
| The encrypted archive of the set, pushed after the driver's `DONE` to `{pins['SET_BRANCH']}` | commit `{pins['SET_COMMIT']}` |
| The branch of the run and its first commit, with the driver's script, the plan, the prompts and the known items | `{pins['BRANCH']}`, commit `{pins['KIT_COMMIT']}` |
| The commit in which the authors start | commit `{pins['AUTHORS']}` |

To be named in the addition:
- known items of this kit that the published table does not have: {', '.join(f'`{x}`' for x in sorted(known - published)) or 'none'}
- items of the published table that this kit does not take as known: {', '.join(f'`{x}`' for x in sorted(published - known)) or 'none'}
- the known places of `serverClassifierContext` with their known values, which need no ruling now (`KNOWN_IN_FIELD` in `programs.py`)
- an item that the driver's script adds and that is never known, `a task of the trial is named`: a line of the harness's that holds a task's coined name. A name that
  is an ordinary word is not looked for""")
