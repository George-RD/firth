#!/usr/bin/env python3
"""Audit a sub-agent author's transcript and write the trimmed log kept with a run.

A sub-agent author (runs 4 and 5) is not sandboxed: it shares the eval
session's shell and files, so nothing but its own choice keeps it from reading
`mvp_tasks.py` or the references. This audit is what checks that choice. The
transcript is the sub-agent's JSONL log; tool calls are `tool_use` blocks in
assistant messages. Allowed, and nothing else:

- Read of the prompt file, or of `repair-<n>.md` in the author's directory;
- Write of `answer-<n>.md` in the author's directory, whose content must be
  the file that was scored (its SHA-256 is compared with the kept copy);
- the hand-back at the end.

With `--check-cmd HARNESS` (S7 run 12's arm B, whose prompt lets the author
run the checker on its own answer file), these are allowed as well:

- Bash running exactly `python3 HARNESS check --lang firth <dir>/answer-<n>.md`
  on one of the author's own answer files, and nothing else: no other
  command, path, option or shell syntax. With `--shell-forms` as well (S7
  run 13), that command may also carry these additions, in this order and
  nothing else, since each only reads the checker's own output:
  - the prefix `cd ROOT && `, where ROOT is the checkout HARNESS is in
    (`ROOT/eval/s7/harness.py`);
  - the suffix ` 2>&1`;
  - one pipe to `head -n N`, `head -N`, `tail -n N`, `tail -N`, or `grep`
    with options from `-n -i -v -c -E -A N -B N -C N` and one quoted
    pattern that does not start with `-` (in double quotes: no backquote, a
    backslash only before one of `| ( ) . ^ $ [ ]`, and `$` only before
    `"` or `|`), and after that grep, at most one more pipe to `head` or
    `tail` as above; then trailing spaces, and nothing else.
  Anything else is flagged: a file operand, any other option (`-f`, `-r`,
  `--include`), a second pipe, `;`, `&&` or `||` elsewhere, `$(`, a
  backquote, `<`, `>` or `>>`.
- Read, Write and Edit of the author's own `answer-<n>.md`, as often as it
  likes. Its writes and edits are replayed in order, and the file they leave
  must be the kept copy that was scored. A write or edit whose tool result
  is an error (an `old_string` not found, a refused write) changed nothing,
  so it is not replayed; its path is still checked. The replay matches
  `old_string` exactly; the Edit tool also accepts curly quotes for straight
  ones, so an answer holding curly quotes could be flagged although the edit
  succeeded.

A write whose tool result is an error is not compared with the kept copy in
either arm, since it wrote nothing. Only a `tool_result` block in a user-type
event, carrying the call's id, marks a call as failed. A kept `answer-<n>.md`
that no successful Write (or, with `--check-cmd`, Edit) in the log produced is
flagged.

Each kept `solutions-<n>.json`, which is what `score` read, must also be the
previous round's solutions updated with the tasks `extract` finds in
`answer-<n>.md`, so a merge between rounds cannot change what was scored.

Each kept `repair-<n>.md`, which is what the author read, must be what
`harness.py repair` builds from `solutions-<n>.json` and `results-<n>.json`,
so feedback cannot show more than the visible example (Codex, on #147).

`--rounds` is the number of feedback rounds the prompt allowed (`harness.py
prompt --rounds`): `repair-1` to `repair-<rounds>` and `answer-1` to
`answer-<rounds + 1>`. A read, write or kept file beyond that is flagged, so a
run cannot score more feedback than it reports (Codex, on #147).

    audit_subagent.py LOG.jsonl --prompt P --dir D --rounds R --lang L [--kept K]
        [--check-cmd HARNESS [--shell-forms]] > transcript.json

`--dir` is where the author wrote (as its log records it); `--kept` is where
the answers are kept now, when they were moved. Exits 1 if any call is flagged.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from harness import extract, repair, select  # noqa: E402


# `--shell-forms` (S7 run 13): what may follow the check command. A grep
# pattern is quoted and cannot start with `-`, so it cannot smuggle in an
# option such as `-r` (which searches the working directory) or `-f FILE`.
# In double quotes, a backslash may only escape a regex character, which the
# shell passes to grep unchanged, and `$` may only end the pattern or come
# before `|`, so nothing is expanded.
_PATTERN = (r"""(?:'(?!-)[^'\n]*'"""
            r"""|"(?!-)(?:[^"\\`$\n]|\\[|().^$\[\]]|\$(?=["|]))*")""")
# S7 run 14 also lets `$` come before `)`, as in `grep -E "^(## |ok$)"`: the
# shell does not expand `$)` either (run 13's B7 used it three times).
_PATTERN14 = _PATTERN.replace(r'\$(?=["|])', r'\$(?=["|)])')
_ENDS = r"(?:head|tail) (?:-n [0-9]+|-[0-9]+)"


def _filter(pattern: str) -> str:
    return (r"(?: \| (?:" + _ENDS + r"|grep(?: (?:-[nivcE]|-[ABC] [0-9]+))* " + pattern
            + r"(?: \| " + _ENDS + r")?))?")


_FILTER = _filter(_PATTERN)


def check_command(check_cmd: Path, run_dir: Path, shell_forms: bool | str = False) -> re.Pattern:
    """The Bash command arm B may run; group 1 is the answer file's number.
    `shell_forms` is False (run 12), True (run 13's forms) or "run14" (run
    13's forms with `$` also allowed before `)` in a grep pattern)."""
    core = (r"python3 " + re.escape(str(check_cmd)) + r" check --lang firth "
            + re.escape(str(run_dir)) + r"/answer-([1-9][0-9]*)\.md")
    if not shell_forms:
        return re.compile(core)
    root = re.escape(str(check_cmd.parents[2]))
    filt = _filter(_PATTERN14) if shell_forms == "run14" else _FILTER
    return re.compile(r"(?:cd " + root + r" && )?" + core + r"(?: 2>&1)?" + filt + r" *")


def allowed(name: str, inp: dict, prompt: Path, run_dir: Path, rounds: int,
            checking: re.Pattern | None) -> bool:
    """Whether one tool call is on the author's list, from the call alone.
    `audit` refuses exactly the calls this refuses, and S7 run 14's author
    hook (`author_hook.py`) asks the same function before a call runs, so the
    two cannot disagree about what is allowed."""
    path = str(inp.get("file_path", ""))
    r = re.fullmatch(re.escape(str(run_dir)) + r"/repair-([1-9][0-9]*)\.md", path)
    w = re.fullmatch(re.escape(str(run_dir)) + r"/answer-([1-9][0-9]*)\.md", path)
    own = bool(w and int(w[1]) <= rounds + 1)
    if checking and name == "Bash":
        c = checking.fullmatch(str(inp.get("command", "")))
        return bool(c and int(c[1]) <= rounds + 1 and set(inp) <= {"command", "description", "timeout"})
    if checking and own and name in ("Read", "Write", "Edit"):
        return True
    if name == "Read" and (path == str(prompt) or (r and int(r[1]) <= rounds)):
        return True
    if name == "Write" and own:
        return True
    return name == "SubagentHandback"


def audit(events: list[dict], prompt: Path, run_dir: Path, kept: Path, rounds: int,
          lang: str, check_cmd: Path | None = None,
          shell_forms: bool | str = False, hook_log: Path | None = None,
          last_write: bool = False) -> tuple[dict, list[str]]:
    reads = {str(prompt)}
    answer = re.compile(re.escape(str(run_dir)) + r"/answer-([1-9][0-9]*)\.md")
    repair = re.compile(re.escape(str(run_dir)) + r"/repair-([1-9][0-9]*)\.md")
    checking = check_command(check_cmd, run_dir, shell_forms) if check_cmd else None
    files: dict[str, str | None] = {}  # arm B: each answer file as its writes and edits leave it
    produced = set()  # answer files a successful Write or Edit of the author's made
    last: dict[str, str] = {}  # with `last_write`: the hash of each answer file's last successful write
    writes: dict[str, int] = {}  # and how many of them there were
    calls, models, times, bad = [], set(), [], []
    failed = errored(events)
    denied, hook_bad = hook_denials(hook_log, events) if hook_log else (set(), [])
    bad += hook_bad
    blocked = 0
    for ev in events:
        msg = ev.get("message") or {}
        if ev.get("type") != "assistant":
            continue
        # Only the author's own turns: the log also carries context the
        # sub-agent inherited from the session that started it, whose times
        # are hours earlier (Codex, on #147).
        if ev.get("timestamp"):
            times.append(ev["timestamp"])
        if msg.get("model"):
            models.add(msg["model"])
        for b in msg.get("content") or []:
            if not isinstance(b, dict) or b.get("type") != "tool_use":
                continue
            name, inp = b.get("name"), b.get("input") or {}
            path = str(inp.get("file_path", ""))
            rec = {"at": ev.get("timestamp"), "tool": name}
            r, w = repair.fullmatch(path), answer.fullmatch(path)
            own = bool(w and int(w[1]) <= rounds + 1)
            ok = allowed(name, inp, prompt, run_dir, rounds, checking)
            if b.get("id") in denied:
                # S7 run 14: the author hook stopped this call before it ran.
                # It changed nothing and is kept in the log, not flagged; a
                # call on the list that the hook stopped means the hook is
                # wrong, and that is flagged.
                rec.update(input=inp, blocked=True)
                blocked += 1
                if ok:
                    bad.append(f"{name}: the hook stopped a call on the list: {json.dumps(inp)[:200]}")
                calls.append(rec)
                continue
            if not ok:
                rec["input"] = inp
                bad.append(f"{name}: {json.dumps(inp)[:200]}")
                calls.append(rec)
                continue
            if checking and name == "Bash":
                c = checking.fullmatch(str(inp.get("command", "")))
                if c and int(c[1]) <= rounds + 1 and set(inp) <= {"command", "description", "timeout"}:
                    rec["check"] = f"answer-{c[1]}.md"
                    if shell_forms:
                        rec["command"] = str(inp["command"])
                else:
                    rec["input"] = inp
                    bad.append(f"{name}: {json.dumps(inp)[:200]}")
            elif checking and own and name in ("Read", "Write", "Edit"):
                rec["path"] = Path(path).name
                if name == "Read":
                    rec.update({k: inp[k] for k in ("offset", "limit") if k in inp})
                elif b.get("id") in failed:
                    rec["tool_error"] = True
                elif name == "Write":
                    produced.add(Path(path).name)
                    files[path] = str(inp.get("content", ""))
                    rec.update(content_chars=len(files[path]),
                               content_sha256=hashlib.sha256(files[path].encode()).hexdigest())
                else:
                    produced.add(Path(path).name)
                    files[path] = replay_edit(files.get(path), inp)
                    rec["edit_chars"] = len(str(inp.get("new_string", "")))
            elif name == "Read" and (path in reads or (r and int(r[1]) <= rounds)):
                rec["path"] = Path(path).name
                # Which part of the file the read asked for, so the log shows
                # whether the author read all of it (reviewer, on #169).
                rec.update({k: inp[k] for k in ("offset", "limit") if k in inp})
            elif name == "Write" and w and int(w[1]) <= rounds + 1:
                content = str(inp.get("content", ""))
                rec.update(path=Path(path).name, content_chars=len(content),
                           content_sha256=hashlib.sha256(content.encode()).hexdigest())
                copy = kept / Path(path).name
                if b.get("id") in failed:
                    rec["tool_error"] = True
                else:
                    produced.add(copy.name)
                    if last_write:
                        last[copy.name] = rec["content_sha256"]
                        writes[copy.name] = writes.get(copy.name, 0) + 1
                    elif not copy.is_file() or hashlib.sha256(copy.read_bytes()).hexdigest() != rec["content_sha256"]:
                        bad.append(f"{copy}: not what the author wrote")
            elif name == "SubagentHandback":
                # Whole, not truncated: the hand-back is evidence about what the
                # author saw (reviewer, on #181).
                rec["input"] = {"message": str(inp.get("message", ""))}
            else:
                rec["input"] = inp
                bad.append(f"{name}: {json.dumps(inp)[:200]}")
            calls.append(rec)
    for path, text in sorted(files.items()):
        copy = kept / Path(path).name
        if text is None:
            bad.append(f"{copy}: an edit of it could not be replayed")
        elif not copy.is_file() or copy.read_text() != text:
            bad.append(f"{copy}: not what the author's writes and edits left")
    bad += [f"{kept / name}: not what the author wrote last" for name, digest in sorted(last.items())
            if not (kept / name).is_file()
            or hashlib.sha256((kept / name).read_bytes()).hexdigest() != digest]
    # A kept answer the author's log never wrote was put there some other way
    # (reviewer, on #190).
    bad += [f"{kept / f'answer-{n}.md'}: no successful write or edit of the author's made it"
            for n in numbered(kept, "answer", "md") if f"answer-{n}.md" not in produced]
    # `harder/audit.py` puts a function of KEPT alone in this one's place.
    bad += solutions_mismatch(kept, produced) if last_write else solutions_mismatch(kept)
    bad += repair_mismatch(kept, lang)
    bad += [f"{p}: beyond the {rounds} feedback round(s) the prompt allowed"
            for p in sorted(kept.iterdir()) if beyond(p.name, rounds)]
    log = {"note": "Trimmed log of the author sub-agent: every tool call it made, with written "
                   "content reduced to a hash. The full answers are the answer-*.md files next to this one.",
           "check_calls": sum("check" in c for c in calls), "blocked_calls": blocked,
           "models": sorted(models), "started": min(times, default=None),
           "finished": max(times, default=None), "tool_calls": calls, "flagged": bad}
    if last_write:
        log["answer_writes"] = writes
    return log, bad


HOOK_MARK = "[s7-author-hook]"


def hook_denials(hook_log: Path, events: list[dict]) -> tuple[set[str], list[str]]:
    """The ids of the calls S7 run 14's author hook stopped. A call counts as
    stopped only when the hook's own log denied it and the author's log holds
    a tool result for that id carrying the hook's mark, so the call did not
    run. A denial the author's log does not show that way is flagged."""
    denials = set()
    for line in hook_log.read_text().splitlines() if hook_log.is_file() else []:
        d = json.loads(line)
        if d.get("decision") == "deny" and d.get("tool_use_id"):
            denials.add(d["tool_use_id"])
    shown = set()
    for ev in events:
        if ev.get("type") != "user":
            continue
        c = (ev.get("message") or {}).get("content")
        for b in c if isinstance(c, list) else []:
            if isinstance(b, dict) and b.get("type") == "tool_result" and HOOK_MARK in json.dumps(b.get("content")):
                shown.add(b.get("tool_use_id"))
    ids = {b.get("id") for ev in events if ev.get("type") == "assistant"
           for b in (ev.get("message") or {}).get("content") or []
           if isinstance(b, dict) and b.get("type") == "tool_use"}
    bad = [f"hook log: denied {i} but the author's log shows no result with the hook's mark"
           for i in sorted(denials & ids - shown)]
    bad += [f"author's log: {i} has the hook's mark but the hook log did not deny it"
            for i in sorted(shown - denials)]
    return denials & ids & shown, bad


def errored(events: list[dict]) -> set[str]:
    """The ids of tool calls whose result the tool reported as an error. Only
    the harness's own tool results count: blocks in user-type events, with an
    id (reviewer, on #190)."""
    out = set()
    for ev in events:
        if ev.get("type") != "user":
            continue
        c = (ev.get("message") or {}).get("content")
        for b in c if isinstance(c, list) else []:
            if (isinstance(b, dict) and b.get("type") == "tool_result" and b.get("is_error")
                    and b.get("tool_use_id") is not None):
                out.add(b["tool_use_id"])
    return out


def replay_edit(text: str | None, inp: dict) -> str | None:
    """`text` after an Edit call, or None when it cannot be replayed: the file
    was not written first, or the old text is not in it exactly as the tool
    requires (once, unless every occurrence is replaced)."""
    old, new = str(inp.get("old_string", "")), str(inp.get("new_string", ""))
    if text is None or not old or old not in text:
        return None
    if inp.get("replace_all"):
        return text.replace(old, new)
    return text.replace(old, new, 1) if text.count(old) == 1 else None


def beyond(name: str, rounds: int) -> bool:
    """A kept answer, solutions or feedback file from a round the prompt did not allow."""
    m = re.fullmatch(r"(answer|solutions|repair|results)-([0-9]+)\.(md|json)", name)
    return bool(m) and int(m[2]) > (rounds if m[1] == "repair" else rounds + 1)


def numbered(kept: Path, kind: str, ext: str) -> list[int]:
    """The round numbers of every kept `kind-N.ext`, gaps included (Codex, on #152)."""
    return sorted(int(m[1]) for p in kept.iterdir()
                  if (m := re.fullmatch(rf"{kind}-([0-9]+)\.{ext}", p.name)))


def repair_mismatch(kept: Path, lang: str) -> list[str]:
    """Each kept repair-N.md that is not the feedback `harness.py repair` builds
    from that round's solutions and results."""
    bad = []
    for n in numbered(kept, "repair", "md"):
        sol, res = kept / f"solutions-{n}.json", kept / f"results-{n}.json"
        if not (sol.is_file() and res.is_file()):
            bad.append(f"{kept / f'repair-{n}.md'}: its round's solutions or results are not kept")
        else:
            want = repair(json.loads(sol.read_text()), json.loads(res.read_text()), lang, select("mvp"))
            if (kept / f"repair-{n}.md").read_text().rstrip("\n") != want.rstrip("\n"):
                bad.append(f"{kept / f'repair-{n}.md'}: not the feedback its round's results give")
    return bad


def solutions_mismatch(kept: Path, written: set[str] | None = None) -> list[str]:
    """Each kept solutions-N.json that is not solutions-(N-1) updated with the
    tasks extracted from answer-N.md (Codex, on #147). With WRITTEN, the answer
    files the log shows a successful write of, an answer that was never written
    may be missing when its solutions are kept and are those of the round before."""
    bad, prev = [], {}
    last = max(numbered(kept, "answer", "md") + numbered(kept, "solutions", "json"), default=0)
    for n in range(1, last + 1):
        if not (kept / f"answer-{n}.md").is_file():
            # A gap would otherwise end the walk before later rounds were compared.
            # Keep walking so a later round's mismatch is listed too (CodeRabbit, on #152).
            sol = kept / f"solutions-{n}.json"
            got = json.loads(sol.read_text()) if sol.is_file() else None
            if written is None or f"answer-{n}.md" in written or got != prev:
                bad.append(f"{kept / f'answer-{n}.md'}: missing (Codex, on #152)")
            # Later rounds build on this round's kept solutions (Codex, on #154).
            prev = prev if got is None else got
            continue
        want = {**prev, **extract((kept / f"answer-{n}.md").read_text())}
        sol = kept / f"solutions-{n}.json"
        if sol.is_file():
            got = json.loads(sol.read_text())
            if got != want:
                diff = sorted(k for k in set(got) | set(want) if got.get(k) != want.get(k))
                bad.append(f"{sol}: not the answers as written (tasks {', '.join(diff)[:200]})")
            prev = got
        else:
            bad.append(f"{sol}: missing, so what was scored is not kept (Codex, on #147)")
            prev = want
    return bad


def main() -> int:
    cli = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    cli.add_argument("log", type=Path)
    cli.add_argument("--prompt", type=Path, required=True)
    cli.add_argument("--dir", type=Path, required=True)
    cli.add_argument("--kept", type=Path)
    cli.add_argument("--rounds", type=int, required=True, help="the feedback rounds the prompt allowed")
    cli.add_argument("--check-cmd", type=Path,
                     help="arm B of S7 runs 12 and 13: the harness whose `check` the author may run")
    cli.add_argument("--shell-forms", action="store_true",
                     help="arm B of S7 run 13: also allow the closed set of additions to the check "
                          "command listed above")
    cli.add_argument("--run14-forms", action="store_true",
                     help="arm B of S7 run 14: run 13's forms, with `$` also allowed before `)`")
    cli.add_argument("--hook-log", type=Path,
                     help="S7 run 14: the author hook's decision log; calls it stopped are kept, not flagged")
    cli.add_argument("--last-write", action="store_true",
                     help="compare only the last successful write of each answer file with the kept "
                          "copy, count the writes, and accept a round without an answer; without "
                          "it every write must match and every answer must be kept")
    cli.add_argument("--lang", required=True, choices=["firth", "python"],
                     help="the language the author wrote, which decides how its feedback is rebuilt")
    a = cli.parse_args()
    if (a.shell_forms or a.run14_forms) and not a.check_cmd:
        cli.error("--shell-forms and --run14-forms need --check-cmd")
    events = [json.loads(l) for l in a.log.read_text().splitlines() if l.strip()]
    log, bad = audit(events, a.prompt, a.dir, a.kept or a.dir, a.rounds, a.lang, a.check_cmd,
                     "run14" if a.run14_forms else a.shell_forms, a.hook_log, a.last_write)
    print(json.dumps(log, indent=2))
    for b in bad:
        print("FLAGGED", b, file=sys.stderr)
    return 1 if bad else 0


if __name__ == "__main__":
    raise SystemExit(main())
