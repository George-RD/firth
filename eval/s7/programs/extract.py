#!/usr/bin/env python3
"""What is kept of an author's raw log, and a last look at everything that is to be pushed.

    extract.py make LOG.jsonl --dir DIR --cwd CWD --prompt P --sent FILE [--ruled FILE] [--no-text] [--show] > extract.json
    extract.py cut LOG.jsonl [--first CUT.json] > cut-log.json
    extract.py check DIR [--prompts DIR] [--ruled FILE] [--show]

A raw log is never archived: beside the author's work it holds ids of the account, the instructions of connected
servers and an index of private notes. Every check runs on the raw log, in the session that ran the author, and
`make` keeps what this file names and nothing else:

- the messages that the driver sent, which FILE holds as a JSON list. A message in the log that is not exactly one of
  them is refused;
- the author's texts and its hand-back; each allowed call with its input, and of any other call the name of a tool of
  the harness's own, and the SHA-256 of its input; of a Read inside DIR, the author's own directory, the numbered lines that a
  file there or the author's own answer has;
- model, the advisor that the harness had on offer, effort, version of the harness, tokens and stop reasons, in their order. These are the harness's, so each is kept only
  if it has the form of a word;
- whether the harness showed the author its one sentence that names Python (`programs.ADVICE`);
- of every other line its type and the names of its keys, with a count. The author's thinking is one of these;
- the SHA-256 and size of the raw log, what the check of the author's tools said, and the SHA-256 of each checker.

`make` refuses when six words in a row of what the author wrote also stand anywhere else in the log, and not in the prompt
or the driver's messages: the author may have repeated a private note. What the author wrote is its texts, its answers and the kept lines
of a read, which it can have put into the file. Everything that is not kept is searched, but for the author's thinking with its
signature, the harness's second copy of its calls, and the one fixed sentence that a `Write` of an answer gives back, whole and with that answer's path,
and the rows that a Read of its own answer, which is not allowed, gives back: each that is, whole and with its number, that line of the author's last
`Write` to the file. It gives their SHA-256, and with `--show` the
words. A paraphrase passes. With `--no-text` the
author's words are left out and their SHA-256 stands in their place, for a sample whose text is withheld.

`cut` says where a log has a line that is not JSON, how many messages of the driver it holds, and when it looked, and
refuses a log that has none. With `--first`, the output of a look before, it gives both looks if they found the same.

`check` refuses a directory with anything in it that looks like an identifier, a key or a private path, under up to four layers of
escapes or under more than four, a file with a quoted `excerpt`, and any file that it cannot read. It changes nothing. It does not
see base64, or a name. Without `--show` it gives a value's SHA-256 alone. A value that stands in the prompts passes, and so
does one of the ruled FILE, which has a value, a tab and the reason on each line: an author's own text can look like an address.
It does not see a telephone number, an address without a dot in its host, or an account's name in the address of a site either.
"""
import argparse
import collections
import hashlib
import html
import json
import posixpath
import re
import sys
from datetime import datetime, timezone
from pathlib import Path
from urllib.parse import unquote

S7 = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(S7), str(S7 / "harder"), str(S7 / "programs")]
import audit_subagent  # noqa: E402
import author_tools  # noqa: E402
from context_seen import COMPACTED, OURS, TAIL  # noqa: E402
from programs import model_name, plain, shown_advice, strings  # noqa: E402

CHECKERS = ("audit_subagent.py", "context_seen.py", "harness.py", "isolate.py", "harder/author_tools.py",
            "programs/audit.py", "programs/programs.py", "programs/extract.py")
FRAME = ("The coordinator sent a message while you were working:\n", TAIL)
TOOLS = ("Agent", "Bash", "Edit", "Glob", "Grep", "Monitor", "NotebookEdit", "Read", "SendMessage", "Skill", "StructuredOutput",
         "SubagentHandback", "Task", "TaskStop", "ToolSearch", "WebFetch", "WebSearch", "Write")
INPUTS = {"Read": ("file_path", "offset", "limit"), "Write": ("file_path", "content"), "SubagentHandback": ("message",),
          "Edit": ("file_path", "old_string", "new_string", "replace_all")}
TEXTS = ("content", "message", "old_string", "new_string")  # the inputs that are the author's own words
RUN = 6  # words in a row
THOUGHT = ("thinking", "signature", "data")  # of a thinking block the author's own, or what the harness makes of it. No other field of it is
WROTE = "File created successfully at: {} (file state is current in your context \u2014 no need to Read it back)"


def digest(x) -> dict:
    data = (x if isinstance(x, str) else json.dumps(x, sort_keys=True)).encode(errors="surrogatepass")
    return {"sha256": hashlib.sha256(data).hexdigest(), "bytes": len(data)}


def word(x):
    """A value of the harness's, if it has the form of a word."""
    return x if x is None or type(x) in (int, bool) or isinstance(x, str) and re.fullmatch(r"[\w.:-]{1,48}", x, re.A) else "(not a word)"


def tool(name) -> str:
    """The name of a tool of the harness's own. Any other can name a connector."""
    return name if name in TOOLS else "(another tool)"


def words(x) -> list[str]:
    return re.findall(r"[^\W_]+", " ".join(strings(x)).lower())


def runs(x) -> set[tuple[str, ...]]:
    w = words(x)
    return {tuple(w[i:i + RUN]) for i in range(len(w) - RUN + 1)}


def numbers(x) -> dict:
    """The token counts of a turn. The rest of `usage` names services and places."""
    return {word(k): v for k, v in x.items() if type(v) is int} if isinstance(x, dict) else {}


def unquoted(x, said: str, read: set[str] = frozenset()) -> list[str]:
    """The rows of a tool's answer that do not repeat SAID, the input of the same call, or a whole row of READ, also
    after the sign that a patch puts in front. A failed Edit quotes its input after `String: `."""
    rows = [row for t in strings(x) for row in re.sub("</?tool_use_error>", "", t).split("\n")]
    return [row for row in rows if row.strip().removeprefix("String: ") not in said and row not in read and (row[:1] not in (" ", "+", "-") or row[1:] not in read)]


def make(log: Path, own: str, cwd: str, prompt: Path, sent: list[str], ruled: Path | None = None,
         no_text: bool = False, show: bool = False, says: list[str] | None = None, heard: list | None = None, whole: list[str] = ()) -> dict:
    """SAYS, HEARD and WHOLE are for the run with the loop (`loop/`): the fixed texts of its hook, a list that gets all that the harness said, and the
    texts that are kept beside the extract, which no single call need hold. There an author can
    read only its prompt and what it or the loop has written, so every numbered row of a read is its own, and so is what it typed: in a call that
    was stopped, where a result quotes the call, and in the summary of a compaction."""
    loop, typed, read = says is not None, {}, set()
    raw = log.read_bytes()
    # `check_log` opens a log by its folder and its agent's id.
    agent = log.stem.removeprefix("agent-")
    if not (named := log.parent / f"agent-{agent}.jsonl").is_file() or not named.samefile(log):
        raise SystemExit(f"{log.name} does not have the form agent-ID.jsonl")
    lines, left, calls, inside, written, answers, back = [], collections.Counter(), 0, {}, {}, {}, {}
    ours, theirs, due, advice = [], [], [s.strip() for s in sent], False
    # What a Read in the author's own directory can show: the driver's files, and what the author wrote.
    own_lines = {row for f in (Path(own).iterdir() if Path(own).is_dir() else ()) if f.is_file() for row in f.read_text(errors="replace").split("\n")}

    def leave(kind: str, x) -> None:
        left[f"{kind}: {', '.join(sorted(str(word(k)) for k in x)) if isinstance(x, dict) else type(x).__name__}"] += 1

    def own_text(text: str):
        ours.append(text)
        return digest(text) if no_text else text
    for n, ev in enumerate((json.loads(line) for line in raw.decode().split("\n") if line.strip()), 1):
        ev = ev if isinstance(ev, dict) else {"type": "(no object)"}
        msg = ev["message"] if isinstance(ev.get("message"), dict) else {}
        if loop and str(msg.get("content")).startswith(COMPACTED):
            leave("compaction", ev)
            ev, msg = {k: v for k, v in ev.items() if k != "message"}, {}
        content, kind = msg.get("content"), word(ev.get("type"))
        blocks = [{"type": "text", "text": content}] if isinstance(content, str) else content if isinstance(content, list) else []
        if loop and "toolUseResult" in ev:
            # It can hold a copy of the file: rows that the author has typed or read, now or before, with their numbers or without.
            read |= {r for b in blocks if isinstance(b, dict) and b.get("tool_use_id") in inside for t in strings(b.get("content")) for row in t.split("\n")
                    if (m := re.match(r" *[0-9]+\t", row)) for r in (row, row[m.end():])}
            ev = {**ev, "toolUseResult": unquoted(ev["toolUseResult"], "\n".join(typed.get(b.get("tool_use_id"), "") for b in blocks if isinstance(b, dict)), read)}
        # All that is not a block of a message, whatever its name, but for the harness's copy of the author's calls.
        theirs += [{k: v for k, v in ev.items() if k != "message" and (k != "wireToolInputs" or kind != "assistant")},
                   {k: v for k, v in msg.items() if k != "content"} if msg else ev.get("message"), content if not blocks else ""]
        kept = []
        for b in blocks:
            if not isinstance(b, dict):
                leave(f"{kind}, block", b)
                theirs.append(b)
            elif ev.get("isApiErrorMessage"):
                kept.append({"API error": word(ev.get("error"))})
                theirs.append(b)
            elif kind == "assistant" and b.get("type") == "text":
                kept.append({"text": own_text(str(b.get("text")))})
                theirs.append({k: v for k, v in b.items() if k not in ("type", "text")})
            elif kind == "assistant" and b.get("type") == "tool_use":
                calls += 1
                name, inp = b.get("name"), b["input"] if isinstance(b.get("input"), dict) else {}
                theirs.append({k: v for k, v in b.items() if k not in ("type", "input")})
                typed[b.get("id")] = "\n".join(strings(b.get("input")))
                read.update(typed[b.get("id")].split("\n"))
                if not audit_subagent.allowed(name, inp, prompt, Path(own), 1, None):
                    kept.append({"call": calls, "tool": tool(name), "not allowed, input": digest(b.get("input"))})
                    if name == "Read" and (path := str(inp.get("file_path"))) in answers:
                        back[b.get("id")] = answers[path]
                    theirs.append("" if loop else b.get("input"))
                    continue
                theirs.append({k: v for k, v in inp.items() if k not in INPUTS[name] or k not in (*TEXTS, "file_path") and word(v) != v})
                if name == "Read" and posixpath.normpath(str(inp["file_path"])).startswith(own + "/"):
                    inside[b.get("id")] = calls
                if name == "Write":
                    own_lines.update(str(inp.get("content")).split("\n"))
                    written[b.get("id")] = WROTE.format(inp["file_path"])
                    answers[inp["file_path"]] = str(inp.get("content")).split("\n")
                kept.append({"call": calls, "tool": name, "input": {
                    k: own_text(str(inp[k])) if k in TEXTS else inp[k] if k == "file_path" else word(inp[k])
                    for k in INPUTS[name] if k in inp}, "other inputs": len(set(inp) - set(INPUTS[name]))})
            elif kind == "user" and b.get("type") == "tool_result" and b.get("tool_use_id") in inside:
                got = b.get("content")
                got = [got] if isinstance(got, str) else strings([x.get("text", "") if isinstance(x, dict) else x for x in got or []])
                is_own = lambda row: (m := re.match(r" *[0-9]+\t", row)) and (loop or row[m.end():] in own_lines)
                rows = [row for t in got for row in t.split("\n")]
                text = "\n".join(filter(is_own, rows))
                ours.append(re.sub(r"^ *[0-9]+\t", "", text, flags=re.M))
                theirs += [{k: v for k, v in b.items() if k != "content"}, b if not isinstance(b.get("content"), str) and any(
                    not isinstance(x, dict) or x.get("type") != "text" or set(x) != {"type", "text"} for x in b.get("content") or []) else "",
                    "\n".join(row for row in rows if not is_own(row))]
                kept.append({"result of": inside[b["tool_use_id"]], "error": bool(b.get("is_error")), "content": digest(text) if no_text else text})
            elif kind == "user" and b.get("type") == "text" and str(b.get("text")).startswith(OURS):
                text = b["text"].strip()
                if not due or text not in (due[0], FRAME[0] + due[0] + FRAME[1]):
                    raise SystemExit(f"line {n}: a message of the driver is not what the driver sent")
                kept.append({"message": due.pop(0)})
                theirs.append({k: v for k, v in b.items() if k not in ("type", "text")})
            else:
                leave(f"{kind}, block {word(b.get('type'))}", b)
                if kind == "assistant" and b.get("type") in ("thinking", "redacted_thinking"):
                    theirs.append({k: v for k, v in b.items() if k not in THOUGHT})
                elif kind == "user" and b.get("type") == "tool_result" and b.get("tool_use_id") in written and b.get("content") == written[b["tool_use_id"]]:
                    theirs.append({k: v for k, v in b.items() if k != "content"})
                elif kind == "user" and b.get("type") == "tool_result" and b.get("tool_use_id") in back and isinstance(b.get("content"), str):
                    # A read of its own answer is not allowed and voids the sample. Its rows are still what the author wrote, each if it is,
                    # whole, the line of that number of its last write before the read. They stand in the extract with that write.
                    wrote = back[b["tool_use_id"]]
                    mine = lambda row: (m := re.fullmatch(r" *([0-9]{1,9})\t(.*)", row)) and 0 < int(m[1]) <= len(wrote) and wrote[int(m[1]) - 1] == m[2]
                    theirs.append({**b, "content": "\n".join(row for row in b["content"].split("\n") if not mine(row))})
                elif loop and b.get("tool_use_id") in typed:
                    theirs.append({**b, "content": unquoted(b.get("content"), typed[b["tool_use_id"]])})
                else:
                    theirs.append(b)
        if kind == "assistant":
            kept = [{"model": model_name(msg.get("model")), "advisor": model_name(ev.get("advisorModel")), "effort": word(ev.get("effort")), "stop": word(msg.get("stop_reason")),
                     "tokens": numbers(msg.get("usage")), "harness": word(ev.get("version"))}, *kept]
        if kept:
            lines.append({"line": n, "at": word(ev.get("timestamp")), "kept": kept})
        else:
            leave(kind, ev)
        if isinstance(ev.get("attachment"), dict):
            leave(f"attachment {word(ev['attachment'].get('type'))}", ev["attachment"])
            advice |= shown_advice(ev)
    if due:
        raise SystemExit(f"{len(due)} messages that the driver sent are not in the log")
    ours += whole
    if heard is not None:
        heard += theirs
    if not no_text:
        known = runs(says or []) | runs(prompt.read_text()) | runs(sent) | (runs(ruled_values(ruled)) if ruled else set())
        if both := sorted((runs(ours) & runs(theirs)) - known):
            raise SystemExit("the author's words also stand in what the harness showed it, and not in the prompt:\n"
                             + "".join(f"  {' '.join(b) if show else digest(' '.join(b))['sha256']}\n" for b in both))
    tools, wrong = author_tools.check_log(log.parent, agent, cwd)
    if log.read_bytes() != raw:
        raise SystemExit(f"{log.name} changed while it was read")
    return {"note": "Made from a raw log that is not published. The checks beside this file ran on that log, and can be repeated on it alone.",
            "raw": {"sha256": hashlib.sha256(raw).hexdigest(), "bytes": len(raw)},
            "tools": {"type": word(tools["type"]), "model": model_name(tools["model"]), "only directory is the one given": tools["cwd"] == [cwd],
                      "tools": sorted(set(tools["tools"]) & set(author_tools.ALLOWED)),
                      "other tools": len(set(tools["tools"]) - set(author_tools.ALLOWED)), "refused": len(wrong)},
            "checkers": {name: hashlib.sha256((S7 / name).read_bytes()).hexdigest() for name in CHECKERS},
            "harness's advice that names Python was shown": advice, "lines": lines, "left out": dict(sorted(left.items()))}


def cut(log: Path, before: dict | None = None) -> dict:
    raw, at, sent = log.read_bytes(), None, 0
    # A message of the driver as it stands in a line, which may be the one that is cut.
    ours = re.compile("|".join(rf'"(?:content|text)": ?"{re.escape(json.dumps(o)[1:-1])}' for o in OURS).encode())
    for n, line in enumerate(raw.split(b"\n"), 1):
        sent += b'"type":"assistant"' not in line.replace(b" ", b"") and bool(ours.search(line))
        try:
            line.strip() and json.loads(line.decode(), parse_int=len)
        except ValueError:
            at = at or n
    if at is None:
        raise SystemExit(f"every line of {log.name} can be read")
    look = {"at": datetime.now(timezone.utc).isoformat(timespec="seconds"), "line": at,
            "raw": {"sha256": hashlib.sha256(raw).hexdigest(), "bytes": len(raw)}}
    if before and (before["round"], before["looks"][0]["line"]) != (sent, at):
        raise SystemExit(f"line {at} is cut after {sent} messages, and the look before found another")
    return {"round": sent, "looks": [*(before["looks"] if before else ()), look]}


# The last look. No pattern asks for a word's end or start: an identifier can follow the `n` of an escaped newline.
FOUND = {"UUID": re.compile(r"[0-9a-f]{8}[\s_:-]?(?:[0-9a-f]{4}[\s_:-]?){3}[0-9a-f]{12}", re.I),
         "id": re.compile(r"(?:session|cse|org|user|account|acct|env|req|toolu|msg|mem|memver|chan|trig|file|wrkspc|ccpool|proj)_"
                          r"(?=[a-z]*[0-9])[0-9a-z]{16,}", re.I),
         "agent id": re.compile(r"a[0-9a-f]{16}", re.I),
         "key": re.compile(r"sk-(?:ant|proj|or|live|test|svcacct)-[\w-]{16,}|sk-[0-9A-Za-z]{20,}|gh[pousr]_[0-9A-Za-z]{20,}|github_pat_\w{20,}|AKIA[0-9A-Z]{16}|xox[a-z]-[\w-]{10,}"
                           r"|eyJ[\w-]{10,}\.eyJ[\w-]{10,}|-----BEGIN [A-Z ]*PRIVATE KEY"),
         "bearer token": re.compile(r"bearer\s+(?=[\w.~+/-]*[0-9])[\w.~+/=-]{8,}", re.I),
         "private path": re.compile(r"/(?:home|Users)/(?!user(?![\w.-]))[\w.-]+|/home/user/(?!firth(?![\w.-]))[\w.-]+|/root/[\w./-]+|/claude-[0-9]+/s/[0-9]+|[A-Z]:\\+Users\\+\w+")}
SHA256 = re.compile(r"(?<![0-9A-Za-z])[0-9a-f]{64}(?![0-9A-Za-z])")
NOBODY = re.compile(r"(?:.*\.)?(?:example(?:\.(?:com|org|net))?|test|invalid|localhost)", re.I)  # RFC 2606
ESCAPES = {"n": "\n", "r": "\r", "t": "\t", "b": " ", "f": " ", "/": "/", '"': '"', "\\": "\\"}
LAYERS = 4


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
        path = f.relative_to(directory).as_posix()
        # The name of a file is pushed as well, and one with a refused value in it is not printed.
        name = path if show or not {v for _, v in private(path)} - allowed else f"(a file, its name with the SHA-256 {digest(path)['sha256']})"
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
        for kind, value in sorted(private(f"{path}\n{text}")):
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
    torn.add_argument("--first", type=Path, help="the output of the look before")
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
    print(json.dumps(cut(a.log, json.loads(a.first.read_text()) if a.first else None) if a.cmd == "cut" else make(
        a.log, posixpath.normpath(a.dir), a.cwd, a.prompt, json.loads(a.sent.read_text()), a.ruled, a.no_text, a.show), indent=1))
    return 0


if __name__ == "__main__":
    sys.exit(main())
