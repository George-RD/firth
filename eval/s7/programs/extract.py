#!/usr/bin/env python3
"""What is kept of an author's raw log, and a last look at everything that is to be pushed.

    extract.py make LOG.jsonl --dir DIR --cwd CWD --prompt P --sent FILE [--ruled FILE] [--no-text] [--show] > extract.json
    extract.py cut LOG.jsonl > cut-log.json
    extract.py check DIR [--prompts DIR] [--ruled FILE] [--show]

A raw log is never archived: beside the author's work it holds ids of the account, the instructions of connected
servers and an index of private notes. Every check runs on the raw log, in the session that ran the author, and
`make` keeps what this file names and nothing else:

- the messages that the driver sent, which FILE holds as a JSON list. A message in the log that is not exactly one of
  them is refused;
- the author's texts and its hand-back; each allowed call with its input, and of any other call the name of a tool that is
  no connector's, and the SHA-256 of its input; the numbered lines of a Read inside DIR, the author's own directory;
- model, effort, version of the harness, tokens and stop reasons, in their order. These are the harness's, so each is kept only
  if it has the form of a word;
- whether the harness showed the author its one sentence that names Python (`programs.ADVICE`);
- of every other line its type and the names of its keys, with a count. The author's thinking is one of these;
- the SHA-256 and size of the raw log, what the check of the author's tools said, and the SHA-256 of each checker.

`make` refuses when six words in a row of what the author wrote also stand in something that the harness put before it,
and not in the prompt: the author may have repeated a private note. It gives their SHA-256, and with `--show` the
words. A paraphrase passes. With `--no-text` the
author's words are left out and their SHA-256 stands in their place, for a sample whose text is withheld.

`cut` says where a log has a line that is not JSON, and refuses a log that has none.

`check` refuses a directory with anything in it that looks like an identifier, a key or a private path, under up to four layers of
escapes or under more than four, a file with a quoted `excerpt`, and any file that it cannot read. It changes nothing. It does not
see base64, or a name. Without `--show` it gives a value's SHA-256 alone. A value that stands in the prompts passes, and so
does one of the ruled FILE, which has a value, a tab and the reason on each line: an author's own text can look like an address.
"""
import argparse
import collections
import hashlib
import html
import json
import posixpath
import re
import sys
import unicodedata
from pathlib import Path
from urllib.parse import unquote

S7 = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(S7), str(S7 / "harder"), str(S7 / "programs")]
import audit_subagent  # noqa: E402
import author_tools  # noqa: E402
from context_seen import OURS  # noqa: E402
from programs import shown_advice, strings  # noqa: E402

CHECKERS = ("audit_subagent.py", "context_seen.py", "harness.py", "isolate.py", "harder/author_tools.py",
            "programs/audit.py", "programs/programs.py", "programs/extract.py")
FRAME = ("The coordinator sent a message while you were working:\n", "\n\nAddress this before completing your current task.")
INPUTS = {"Read": ("file_path", "offset", "limit"), "Write": ("file_path", "content"), "SubagentHandback": ("message",)}
REMINDER = re.compile(r"<system-reminder>.*?(?:</system-reminder>|\Z)", re.S)
RUN = 6  # words in a row


def digest(x) -> dict:
    data = (x if isinstance(x, str) else json.dumps(x, sort_keys=True)).encode(errors="surrogatepass")
    return {"sha256": hashlib.sha256(data).hexdigest(), "bytes": len(data)}


def word(x):
    """A value of the harness's, if it has the form of a word."""
    return x if x is None or type(x) is int or isinstance(x, str) and re.fullmatch(r"[\w.:-]{1,48}", x, re.A) else "(not a word)"


def tool(name) -> str:
    """The name of a tool. That of a connector's names the connector."""
    return "(a connector's tool)" if str(name).startswith("mcp__") else word(name)


def words(x) -> list[str]:
    return re.findall(r"\w+", " ".join(strings(x)).lower())


def runs(x) -> set[tuple[str, ...]]:
    w = words(x)
    return {tuple(w[i:i + RUN]) for i in range(len(w) - RUN + 1)}


def numbers(x) -> dict:
    """The token counts of a turn. The rest of `usage` names services and places."""
    return {word(k): v for k, v in x.items() if type(v) is int} if isinstance(x, dict) else {}


def make(log: Path, own: str, cwd: str, prompt: Path, sent: list[str], ruled: Path | None = None,
         no_text: bool = False, show: bool = False) -> dict:
    raw = log.read_bytes()
    lines, left, calls, inside = [], collections.Counter(), 0, {}
    ours, theirs, due, advice = [], [], [s.strip() for s in sent], False

    def leave(kind: str, x) -> None:
        left[f"{kind}: {', '.join(sorted(str(word(k)) for k in x)) if isinstance(x, dict) else type(x).__name__}"] += 1

    def own_text(text: str):
        ours.append(text)
        return digest(text) if no_text else text
    for n, ev in enumerate((json.loads(line) for line in raw.decode().split("\n") if line.strip()), 1):
        ev = ev if isinstance(ev, dict) else {"type": "(no object)"}
        msg = ev["message"] if isinstance(ev.get("message"), dict) else {}
        content, kind = msg.get("content"), word(ev.get("type"))
        blocks = [{"type": "text", "text": content}] if isinstance(content, str) else content if isinstance(content, list) else []
        kept = []
        for b in blocks:
            if not isinstance(b, dict):
                leave(f"{kind}, block", b)
            elif ev.get("isApiErrorMessage"):
                kept.append({"API error": word(ev.get("error"))})
            elif kind == "assistant" and b.get("type") == "text":
                kept.append({"text": own_text(str(b.get("text")))})
            elif kind == "assistant" and b.get("type") == "tool_use":
                calls += 1
                name, inp = b.get("name"), b["input"] if isinstance(b.get("input"), dict) else {}
                if not audit_subagent.allowed(name, inp, prompt, Path(own), 1, None):
                    kept.append({"call": calls, "tool": tool(name), "not allowed, input": digest(b.get("input"))})
                    continue
                if name == "Read" and posixpath.normpath(str(inp["file_path"])).startswith(own + "/"):
                    inside[b.get("id")] = calls
                kept.append({"call": calls, "tool": name, "input": {
                    k: own_text(str(inp[k])) if k in ("content", "message") else inp[k] if k == "file_path" else word(inp[k])
                    for k in INPUTS[name] if k in inp}, "other inputs": len(set(inp) - set(INPUTS[name]))})
            elif kind == "user" and b.get("type") == "tool_result" and b.get("tool_use_id") in inside:
                got = b.get("content")
                got = got if isinstance(got, str) else "\n".join(strings([x.get("text", "") for x in got or [] if isinstance(x, dict)]))
                rows = [row for row in REMINDER.sub("", got).split("\n") if re.match(r" *[0-9]+\t", row)]
                text = "\n".join(rows)
                kept.append({"result of": inside[b["tool_use_id"]], "error": bool(b.get("is_error")), "content": digest(text) if no_text else text})
            elif kind == "user" and b.get("type") == "text" and str(b.get("text")).startswith(OURS):
                text = b["text"].strip()
                if not due or text not in (due[0], FRAME[0] + due[0] + FRAME[1]):
                    raise SystemExit(f"line {n}: a message of the driver is not what the driver sent")
                kept.append({"message": due.pop(0)})
            else:
                leave(f"{kind}, block {word(b.get('type'))}", b)
                if kind == "user" and b.get("type") == "text":
                    theirs.append(b.get("text"))
                elif kind == "user" and b.get("type") == "tool_result":
                    theirs.append(b.get("content"))
        if kind == "assistant":
            kept = [{"model": word(msg.get("model")), "effort": word(ev.get("effort")), "stop": word(msg.get("stop_reason")),
                     "tokens": numbers(msg.get("usage")), "harness": word(ev.get("version"))}, *kept]
        if kept:
            lines.append({"line": n, "at": word(ev.get("timestamp")), "kept": kept})
        else:
            leave(kind, ev)
        if isinstance(ev.get("attachment"), dict):
            leave(f"attachment {word(ev['attachment'].get('type'))}", ev["attachment"])
            theirs += [ev["attachment"], ev.get("rendered")]
            advice |= shown_advice(ev)
    if due:
        raise SystemExit(f"{len(due)} messages that the driver sent are not in the log")
    if not no_text:
        known = runs(prompt.read_text()) | runs(sent) | (runs(ruled_values(ruled)) if ruled else set())
        if both := sorted((runs(ours) & runs(theirs)) - known):
            raise SystemExit("the author's words also stand in what the harness showed it, and not in the prompt:\n"
                             + "".join(f"  {' '.join(b) if show else digest(' '.join(b))['sha256']}\n" for b in both))
    tools, wrong = author_tools.check_log(log.parent, log.stem.removeprefix("agent-"), cwd)
    return {"note": "Made from a raw log that is not published. The checks beside this file ran on that log, and can be repeated on it alone.",
            "raw": {"sha256": hashlib.sha256(raw).hexdigest(), "bytes": len(raw)},
            "tools": {"type": word(tools["type"]), "model": word(tools["model"]), "only directory is the one given": tools["cwd"] == [cwd],
                      "tools": sorted(set(tools["tools"]) & set(author_tools.ALLOWED)),
                      "other tools": len(set(tools["tools"]) - set(author_tools.ALLOWED)), "refused": len(wrong)},
            "checkers": {name: hashlib.sha256((S7 / name).read_bytes()).hexdigest() for name in CHECKERS},
            "harness's advice that names Python was shown": advice, "lines": lines, "left out": dict(sorted(left.items()))}


def cut(log: Path) -> dict:
    raw = log.read_bytes()
    for n, line in enumerate(raw.split(b"\n"), 1):
        try:
            line.strip() and json.loads(line.decode())
        except ValueError:
            return {"line": n, "raw": {"sha256": hashlib.sha256(raw).hexdigest(), "bytes": len(raw)}}
    raise SystemExit(f"every line of {log.name} can be read")


# The last look. No pattern asks for a word's end or start: an identifier can follow the `n` of an escaped newline.
FOUND = {"UUID": re.compile(r"[0-9a-f]{8}[\s_:-]?(?:[0-9a-f]{4}[\s_:-]?){3}[0-9a-f]{12}", re.I),
         "id": re.compile(r"(?:session|cse|org|user|account|acct|env|req|toolu|msg|mem|memver|chan|trig|file|wrkspc|ccpool|proj)_"
                          r"(?=[a-z]*[0-9])[0-9a-z]{16,}", re.I),
         "agent id": re.compile(r"a[0-9a-f]{16}", re.I),
         "key": re.compile(r"sk-(?:ant|proj|or|live|test|svcacct)-[\w-]{16,}|sk-[0-9A-Za-z]{20,}|gh[pousr]_[0-9A-Za-z]{20,}|github_pat_\w{20,}|AKIA[0-9A-Z]{16}|xox[a-z]-[\w-]{10,}"
                           r"|eyJ[\w-]{10,}\.eyJ[\w-]{10,}|-----BEGIN [A-Z ]*PRIVATE KEY"),
         "private path": re.compile(r"/(?:home|Users)/(?!user(?![\w.-]))[\w.-]+|/root/\.claude[\w./-]*|/claude-[0-9]+/s/[0-9]+|[A-Z]:\\+Users\\+\w+")}
SHA256 = re.compile(r"(?<![0-9A-Za-z])[0-9a-f]{64}(?![0-9A-Za-z])")
NOBODY = re.compile(r"(?:.*\.)?(?:example(?:\.(?:com|org|net))?|test|invalid|localhost)", re.I)  # RFC 2606
ESCAPES = {"n": "\n", "r": "\r", "t": "\t", "b": " ", "f": " ", "/": "/", '"': '"', "\\": "\\"}
LAYERS = 4


def plain(text: str) -> str:
    """TEXT in one form: full-width signs as ASCII, every dash as a hyphen, nothing that has no width."""
    if text.isascii():
        return text
    return "".join("-" if (kind := unicodedata.category(c)) == "Pd" else "" if kind == "Cf" else c for c in unicodedata.normalize("NFKC", text))


def unescape(text: str) -> str:
    inner = re.sub(r"\\(?:u([0-9a-fA-F]{4})|x([0-9a-fA-F]{2})|(.))", lambda m: chr(int(m[1] or m[2], 16)) if m[1] or m[2] else
                   ESCAPES.get(m[3], m[0]), text, flags=re.S)
    return plain(html.unescape(unquote(inner)))


def private(text: str) -> set[tuple[str, str]]:
    found, view = set(), plain(text)
    for layer in range(LAYERS + 1):
        short = SHA256.sub(" ", view)
        found |= {(kind, m[0]) for kind, pattern in FOUND.items() for m in pattern.finditer(short)}
        for at in (m.start() for m in re.finditer("@", short)):
            name = re.search(r"(?:[\"'][\w .+-]+[\"']|[\w.+-]+)\Z", short[max(0, at - 64):at])
            host = re.match(r"[\w-]+(?:\.[\w-]+)+", short[at + 1:at + 254])
            if name and host and not NOBODY.fullmatch(host[0]):
                found.add(("address", f"{name[0]}@{host[0]}"))
        if (inner := unescape(view)) == view:
            return found
        view = inner
    return found | {("text under too many escapes", text)}


def ruled_values(file: Path) -> list[str]:
    out = []
    for line in file.read_text().splitlines():
        value, _, reason = line.partition("\t")
        if not value or not reason.strip():
            raise SystemExit(f"{file} has a line without a value, a tab and a reason")
        out.append(value)
    return out


def check(directory: Path, prompts: Path | None, ruled: Path | None, show: bool = False) -> list[str]:
    if not directory.is_dir():
        return [f"{directory} is no directory"]
    allowed = {value for f in sorted(prompts.iterdir()) for _, value in private(f.read_text())} if prompts else set()
    allowed |= set(ruled_values(ruled)) if ruled else set()
    bad = []
    for f in sorted(p for p in directory.rglob("*") if p.is_symlink() or not p.is_dir()):
        name = f.relative_to(directory).as_posix()
        try:
            if f.is_symlink() or not f.is_file() or f.suffix not in (".json", ".md", ".tsv", ".txt", ".py"):
                raise ValueError("not a file of a kind that is read")
            text = f.read_bytes().decode()
            if f.suffix == ".json":
                # Objects as lists of pairs, so that a name given twice is seen twice.
                found = set()
                pairs = json.loads(text, object_pairs_hook=lambda p: found.update(k for k, _ in p) or p)
                text = "\n".join(strings(pairs))
                if "excerpt" in found:
                    raise ValueError("it quotes what the harness showed an author")
        except ValueError as e:
            bad.append(f"{name}: refused: {e}")
            continue
        # The name of a file is pushed as well.
        for kind, value in sorted(private(f"{name}\n{text}")):
            if value not in allowed:
                bad.append(f"{name}: {kind} {value[:500] if show else 'with the SHA-256 ' + digest(value)['sha256']}")
    return bad


def main() -> int:
    cli = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = cli.add_subparsers(dest="cmd", required=True)
    one, torn, all_ = sub.add_parser("make"), sub.add_parser("cut"), sub.add_parser("check")
    for c in (one, torn):
        c.add_argument("log", type=Path)
    one.add_argument("--dir", required=True, help="the author's own directory, as the author names it")
    one.add_argument("--cwd", required=True, help="the authors' working directory")
    one.add_argument("--prompt", type=Path, required=True)
    one.add_argument("--sent", type=Path, required=True)
    one.add_argument("--no-text", action="store_true")
    all_.add_argument("directory", type=Path)
    all_.add_argument("--prompts", type=Path)
    for c in (one, all_):
        c.add_argument("--show", action="store_true", help="print the values, for the one who rules on them")
        c.add_argument("--ruled", type=Path)
    a = cli.parse_args()
    if a.cmd == "check":
        bad = check(a.directory, a.prompts, a.ruled, a.show)
        print("".join(f"{line}\n" for line in bad), end="")
        return bool(bad)
    print(json.dumps(cut(a.log) if a.cmd == "cut" else make(
        a.log, posixpath.normpath(a.dir), a.cwd, a.prompt, json.loads(a.sent.read_text()), a.ruled, a.no_text, a.show), indent=1))
    return 0


if __name__ == "__main__":
    sys.exit(main())
