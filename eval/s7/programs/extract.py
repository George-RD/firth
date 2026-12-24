#!/usr/bin/env python3
"""What is kept of an author's raw log, and a last look at everything that is to be pushed.

    extract.py make LOG.jsonl --dir DIR --cwd CWD > extract.json
    extract.py check DIR [--prompts DIR] [--ruled FILE]

A raw log is never archived: beside the author's work it holds ids of the account, the instructions of connected
servers and an index of private notes. Every check runs on the raw log, in the session that ran the author, and
`make` keeps what this file names and nothing else:

- the messages of this evaluation; the author's texts; each tool call with its name and input; the result of a Read or
  a Write inside DIR, the author's own directory; model, version of the harness, tokens, stop reasons and their order;
- of every other line its type and the names of its keys, with a count;
- the SHA-256 and size of the raw log, the record of the author's tools, and the SHA-256 of each checker.

So the answers can be scored from the archive, but the checks can be repeated only on a log that is not published.

`check` refuses a directory with anything in it that looks like an identifier, however it is escaped, and any file that it
cannot read. It changes nothing. A value that stands in the prompts passes, and so does one of FILE, which has a value, a tab
and the reason on each line: an author's own text can look like an address.
"""
import argparse
import collections
import hashlib
import json
import posixpath
import re
import sys
from pathlib import Path
from urllib.parse import unquote

S7 = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(S7), str(S7 / "harder")]
import author_tools  # noqa: E402

CHECKERS = ("audit_subagent.py", "context_seen.py", "harness.py", "isolate.py", "harder/author_tools.py",
            "programs/audit.py", "programs/programs.py", "programs/extract.py")
# The two messages of the driver, without what the harness puts around them.
OURS = re.compile(r'You are the author in a programming evaluation\..*?reply "done"\.|Feedback round 1 of 1:.*?reply "done"\.', re.S)


def numbers(x) -> dict:
    """The token counts of a turn. The rest of `usage` names services and places."""
    return {k: v for k, v in (x or {}).items() if type(v) is int}


def result(content) -> dict:
    """The lines of a result that are the file's, or say that it was written. The harness can add a reminder to it."""
    text = content if isinstance(content, str) else "\n".join(str(b.get("text", "")) for b in content or [])
    lines = text.split("\n")
    kept = [line for line in lines if re.match(r" *[0-9]+\t|File created successfully at: |The file \S+ has been updated", line)]
    return {"content": "\n".join(kept), "lines left out": len(lines) - len(kept)}


def make(log: Path, own: str, cwd: str) -> dict:
    raw = log.read_bytes()
    lines, left, calls, inside = [], collections.Counter(), {}, set()

    def leave(kind: str, x) -> None:
        left[f"{kind}: {', '.join(sorted(map(str, x))) if isinstance(x, dict) else type(x).__name__}"] += 1
    for n, ev in enumerate((json.loads(line) for line in raw.decode().split("\n") if line.strip()), 1):
        msg = ev.get("message") if isinstance(ev.get("message"), dict) else {}
        content = msg.get("content")
        blocks = [{"type": "text", "text": content}] if isinstance(content, str) else content or []
        kept, kind = [], str(ev.get("type"))
        for b in blocks:
            if not isinstance(b, dict):
                leave(f"{kind}, block", b)
            elif ev.get("isApiErrorMessage"):
                kept.append({"API error": ev.get("error")})
            elif kind == "assistant" and b.get("type") == "text":
                kept.append({"text": b["text"]})
            elif kind == "assistant" and b.get("type") == "tool_use":
                calls[b.get("id")] = len(calls) + 1
                path = posixpath.normpath(str((b.get("input") or {}).get("file_path")))
                if b.get("name") in ("Read", "Write") and path.startswith(own.rstrip("/") + "/"):
                    inside.add(b.get("id"))
                kept.append({"call": calls[b.get("id")], "tool": b.get("name"), "input": b.get("input")})
            elif kind == "user" and b.get("type") == "tool_result" and b.get("tool_use_id") in inside:
                kept.append({"result of": calls[b["tool_use_id"]], "error": bool(b.get("is_error")), **result(b.get("content"))})
            elif kind == "user" and b.get("type") == "text" and (said := OURS.search(b["text"])):
                kept.append({"message": said[0]})
            else:
                leave(f"{kind}, block {b.get('type')}", b)
        if kind == "assistant":
            kept = [{"model": msg.get("model"), "effort": ev.get("effort"), "stop": msg.get("stop_reason"),
                     "tokens": numbers(msg.get("usage")), "harness": ev.get("version")}, *kept]
        if kept:
            lines.append({"line": n, "at": ev.get("timestamp"), "kept": kept})
        else:
            leave(kind, ev)
            if isinstance(ev.get("attachment"), dict):
                leave(f"attachment {ev['attachment'].get('type')}", ev["attachment"])
    tools, wrong = author_tools.check_log(log.parent, log.stem.removeprefix("agent-"), cwd)
    del tools["agent"]
    return {"note": "Made from a raw log that is not published. The checks beside this file ran on that log, and can be repeated on it alone.",
            "raw": {"sha256": hashlib.sha256(raw).hexdigest(), "bytes": len(raw)}, "tools": {**tools, "refused": wrong},
            "checkers": {name: hashlib.sha256((S7 / name).read_bytes()).hexdigest() for name in CHECKERS},
            "lines": lines, "left out": dict(sorted(left.items()))}


# The last look. No pattern asks for a word's end or start: an identifier can follow the `n` of an escaped newline.
IDS = {"UUID": re.compile(r"[0-9a-f]{8}-?(?:[0-9a-f]{4}-?){3}[0-9a-f]{12}", re.I),
       "id": re.compile(r"(?:session|cse|org|user|account|acct|env|req|toolu|msg|mem|memver)_(?=[a-z]*[0-9])[0-9a-z]{16,}", re.I),
       "agent id": re.compile(r"a[0-9a-f]{16}", re.I)}
SHA256 = re.compile(r"(?<![0-9A-Za-z])[0-9a-f]{64}(?![0-9A-Za-z])")
NOBODY = re.compile(r"(?:.*\.)?(?:example(?:\.(?:com|org|net))?|test|invalid|localhost)", re.I)  # RFC 2606
ESCAPES = {"n": "\n", "r": "\n", "t": "\t", "b": " ", "f": " ", "/": "/", '"': '"', "\\": "\\"}


def views(text: str) -> list[str]:
    """TEXT, and what is under up to four layers of JSON and URL escapes."""
    out = [text]
    for _ in range(4):
        inner = unquote(re.sub(r"\\(?:u([0-9a-fA-F]{4})|(.))", lambda m: chr(int(m[1], 16)) if m[1] else ESCAPES.get(m[2], m[0]),
                               out[-1], flags=re.S))
        if inner == out[-1]:
            break
        out.append(inner)
    return out


def strings(x) -> list[str]:
    """Every string and number of a JSON value whose objects were read as lists of pairs."""
    return [t for v in x for t in strings(v)] if isinstance(x, (list, tuple)) else [str(x)]


def private(text: str) -> set[tuple[str, str]]:
    found = set()
    for view in views(text):
        view = SHA256.sub(" ", view)
        found |= {(kind, m[0]) for kind, pattern in IDS.items() for m in pattern.finditer(view)}
        for at in (m.start() for m in re.finditer("@", view)):
            name = re.search(r"[\w.+-]+\Z", view[max(0, at - 64):at])
            host = re.match(r"[\w-]+(?:\.[\w-]+)+", view[at + 1:at + 254])
            if name and host and not NOBODY.fullmatch(host[0]):
                found.add(("address", f"{name[0]}@{host[0]}"))
    return found


def check(directory: Path, prompts: Path | None, ruled: Path | None) -> list[str]:
    if not directory.is_dir():
        return [f"{directory} is no directory"]
    allowed = {value for f in sorted(prompts.iterdir()) for _, value in private(f.read_text())} if prompts else set()
    for line in ruled.read_text().splitlines() if ruled else ():
        value, _, reason = line.partition("\t")
        if not value or not reason.strip():
            return [f"{ruled} has a line without a value, a tab and a reason"]
        allowed.add(value)
    bad = []
    for f in sorted(p for p in directory.rglob("*") if p.is_symlink() or not p.is_dir()):
        name = f.relative_to(directory).as_posix()
        try:
            if f.is_symlink() or not f.is_file() or f.suffix not in (".json", ".md", ".tsv", ".txt", ".py"):
                raise ValueError("not a file of a kind that is read")
            text = f.read_bytes().decode()
            if f.suffix == ".json":
                text = "\n".join(strings(json.loads(text, object_pairs_hook=list)))
        except ValueError as e:
            bad.append(f"{name}: cannot be read: {e}")
            continue
        # The name of a file is pushed as well.
        bad += [f"{name}: {kind} {value}" for kind, value in sorted(private(f"{name}\n{text}")) if value not in allowed]
    return bad


def main() -> int:
    cli = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = cli.add_subparsers(dest="cmd", required=True)
    one, all_ = sub.add_parser("make"), sub.add_parser("check")
    one.add_argument("log", type=Path)
    one.add_argument("--dir", required=True, help="the author's own directory, as the author names it")
    one.add_argument("--cwd", required=True, help="the authors' working directory")
    all_.add_argument("directory", type=Path)
    all_.add_argument("--prompts", type=Path)
    all_.add_argument("--ruled", type=Path)
    a = cli.parse_args()
    if a.cmd == "make":
        print(json.dumps(make(a.log, posixpath.normpath(a.dir), a.cwd), indent=1))
        return 0
    bad = check(a.directory, a.prompts, a.ruled)
    print("".join(f"{line}\n" for line in bad), end="")
    return bool(bad)


if __name__ == "__main__":
    sys.exit(main())
