#!/usr/bin/env python3
"""Take the identifiers of the account out of a trial's files before they are pushed, encrypted or not:
the key of the archives is published with the results.

    scrub.py copy LOG TO --ids IDS [--prompt P]    a raw log, its meta file or the list of ids, cleaned
    scrub.py check DIR [--prompt P]                name every file under DIR that holds one, without its value

Every UUID, `session_...` or `org_...` id, agent id and e-mail address becomes a placeholder of the same
length, the same one wherever the same value stands in the file. An agent id of IDS becomes that of its line
there, in every file alike, so `programs.py log`, the audit and the context scan say the same of the copy as of
the log. What stands in the prompt and addresses of the reserved example domains stay: those are not the
account's, and the audit compares what the author wrote with its answer.
"""
from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path

PRIVATE = {
    "UUID": re.compile(r"(?<![0-9a-f])[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}(?![0-9a-f])", re.I),
    "id": re.compile(r"(?<![A-Za-z0-9])(?:session|cse|org|user|account|acct|env|req)_[0-9A-Za-z]{16,}"),
    "agent id": re.compile(r"(?<![0-9A-Za-z])a[0-9a-f]{16}(?![0-9A-Za-z])"),
    "e-mail address": re.compile(r"[\w.+-]+@[\w-]+(?:\.[\w-]+)+"),
}
# What `Scrubber` puts there, and addresses that nobody can have (RFC 2606).
PLACEHOLDER = re.compile(r"0{8}-0000-0000-0000-[0-9]{12}|[a-z]+_0{6}[0-9]+|af?0{8}[0-9]+|x+@x+\.x+"
                         r"|.*@(?:[\w-]+\.)*(?:example(?:\.(?:com|org|net))?|test|invalid|localhost)")


class Scrubber:
    def __init__(self, ids: dict[str, str], prompt: str = ""):
        self.agents = {agent: f"a{n:016}" for n, agent in enumerate(ids.values(), 1)}
        self.prompt, self.seen = prompt, {}

    def one(self, kind: str, value: str) -> str:
        if PLACEHOLDER.fullmatch(value) or value in self.prompt:
            return value
        if value in self.agents:
            return self.agents[value]
        n = self.seen.setdefault(value, len(self.seen) + 1)
        if kind == "UUID":
            return f"00000000-0000-0000-0000-{n:012}"
        if kind == "agent id":
            return f"af{n:015}"
        if kind == "id":
            head = value.split("_")[0] + "_"
            return head + str(n).zfill(len(value) - len(head))
        name, _, host = value.partition("@")
        return "x" * len(name) + "@" + "x" * (len(host) - 2) + ".x"

    def text(self, text: str) -> str:
        for kind, pattern in PRIVATE.items():
            text = pattern.sub(lambda m: self.one(kind, m[0]), text)
        return text

    def tree(self, x):
        """Strings one by one: in the text of a JSON file, `\\n` before an address would lose its `n`."""
        if isinstance(x, dict):
            return {self.text(k): self.tree(v) for k, v in x.items()}
        return [self.tree(v) for v in x] if isinstance(x, list) else self.text(x) if isinstance(x, str) else x

    def file(self, name: str, text: str) -> str:
        if not name.endswith((".json", ".jsonl")):
            return self.text(text)
        parts = text.split("\n") if name.endswith(".jsonl") else [text]
        return "".join(json.dumps(self.tree(json.loads(p))) + "\n" for p in parts if p.strip())


def strings(x) -> list[str]:
    if isinstance(x, dict):
        return [*map(str, x), *(t for v in x.values() for t in strings(v))]
    return [t for v in x for t in strings(v)] if isinstance(x, list) else [str(x)]


def content(file: Path) -> str:
    """The text of a file, that of a JSON file without its escapes. One that cannot be read as JSON is taken as it is."""
    text = file.read_text(errors="replace")
    try:
        parts = {".json": [text], ".jsonl": text.split("\n")}.get(file.suffix, [])
        return "\n".join(t for part in parts if part.strip() for t in strings(json.loads(part))) if parts else text
    except json.JSONDecodeError:
        return text


def private(text: str, prompt: str = "") -> dict[str, int]:
    """How many different private values of each kind TEXT holds."""
    found = {kind: {v for v in pattern.findall(text) if not PLACEHOLDER.fullmatch(v) and v not in prompt}
             for kind, pattern in PRIVATE.items()}
    return {kind: len(values) for kind, values in found.items() if values}


def main() -> int:
    cli = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = cli.add_subparsers(dest="cmd", required=True)
    copy, check = sub.add_parser("copy"), sub.add_parser("check")
    copy.add_argument("source", type=Path)
    copy.add_argument("to", type=Path)
    copy.add_argument("--ids", type=Path, required=True)
    check.add_argument("directory", type=Path)
    for c in (copy, check):
        c.add_argument("--prompt", type=Path)
    a = cli.parse_args()
    prompt = a.prompt.read_text() if a.prompt else ""
    if a.cmd == "copy":
        ids = dict(line.split()[:2] for line in a.ids.read_text().splitlines() if line.strip())
        a.to.write_text(Scrubber(ids, prompt).file(a.source.name, a.source.read_text()))
        return 0
    bad = 0
    for f in sorted(p for p in a.directory.rglob("*") if p.is_file()):
        # The name of a file is pushed as well.
        if found := private(f"{f.relative_to(a.directory)}\n{content(f)}", prompt):
            print(f"{f.relative_to(a.directory)}: " + ", ".join(f"{n} {kind}" for kind, n in found.items()))
            bad += 1
    return bad > 0


if __name__ == "__main__":
    sys.exit(main())
