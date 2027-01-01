#!/usr/bin/env python3
"""List everything put into an author's context that the author did not fetch.

`audit_subagent.py` checks what an author *called*. That is not the whole of
what it saw: run 10's sample B8 was handed another author's name and the path
of that author's output log by a `task_status` attachment the harness injected,
without making any call (`runs/2026-09-29-control/8ea4a1d/haiku-firth-8/`).
Sample independence therefore rests on what each author was shown, not only on
what it read, so this script scans a raw author log and lists every item that
is neither

- the author's own turn (an assistant message), nor
- a result of one of the author's own tool calls, nor
- a message from the eval session that dispatched it (the run's own
  instructions, which `runs/2026-09-29-control/instructions.py` compares
  between arms).

Everything else is injected: harness reminders and nudges, environment and
model notices, context compactions, and attachments about other tasks. Each is
kept with its kind, its time and, when it names one, the other sample or task
it mentions. An item that names another sample or points at another author's
files is reported as `cross_sample`, and the exit status is 1.

    context_seen.py LOG.jsonl --sample haiku-firth-8 --label B8 --arm 8ea4a1d > context-seen.json
    context_seen.py --self-test

The run's own instructions are recognised by their opening words, so a message
the eval session did not send cannot be mistaken for one.
"""
from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path

# The two messages the eval session sends an author; anything else in a user
# turn was put there by the harness.
OURS = ("You are the author in a programming evaluation.",
        "The coordinator sent a message while you were working:\nFeedback round ")
# The last words of both in the trial of whole programs, and what the harness puts after the second.
# Anything else behind them is the harness's.
DONE, TAIL = 'reply "done".', "\n\nAddress this before completing your current task."
SAMPLE = re.compile(r"haiku-(?:firth|python)-([0-9]+)")
# The harder tier's scored run names a sample by subject, language and number
# (`sonnet-python-2`, `deepseek-firth-5`, `haiku-python-1`), so the same number
# in another subject or language is another author: compare whole names, not
# numbers. Haiku names are compared whole too (`todo.s7-context-seen-haiku-whole-names`);
# SAMPLE's number rule still runs for them, so nothing it flagged goes unflagged.
# The trial of whole programs (`programs/`) names a sample `r8-017`, which gives
# away neither its language nor its task. The run with the loop (`loop/`) names one `mvp-017`.
SAMPLE_NAME = re.compile(r"(?<![\w-])((?:sonnet|deepseek|haiku)-(?:firth|python)-[0-9]+|(?:r8|mvp)-[0-9]{3})(?![\w-])")
TASKS = re.compile(r"/tasks/([0-9a-f]{8,})")
# How the eval session labels its authors when it starts them ("Control author
# B10"); the harness can repeat another task's label with no path (Codex, on #181).
# Runs 10 to 13 label an author `B7`; run 14 adds its session, `s2-B7`. The trial
# of whole programs uses the sample's name, `r8-017`.
LABEL = re.compile(r"\bauthor ((?:s[1-5]-)?[AB][0-9]+|(?:r8|mvp)-[0-9]{3})\b")
# Run 10's two arms: commit and the worktree it was checked out in. The same
# sample number exists in both, so a sample is named by arm and number
# (reviewer, on #181).
#
# Run 11 (`runs/2026-09-29-locals-guide/`) puts both arms in one worktree, in
# the run directories `arm-a` and `arm-b`, so an arm is named by its directory
# and a path into the other arm's directory is what crosses. `--arm-set`
# picks the table; run 10's stays the default so its recorded commands still
# give the same output.
ARM_SETS = {
    "run10": {"4c379e0": ("firth-r8", ("4c379e0", "firth-r8/eval")),
              "8ea4a1d": ("firth-v9", ("8ea4a1d", "firth-v9/eval"))},
    # Arm B's treatment also lives beside the arm directories, in
    # arm-b-paragraph.md, and any part of its text can appear with no path
    # (Codex, on #184): every clause of it is a marker, below.
    "run11": {"arm-a": (None, ("arm-a/",)), "arm-b": (None, ("arm-b/", "arm-b-paragraph"))},
}
RUN11 = Path(__file__).resolve().parent / "runs" / "2026-09-29-locals-guide"
# Run 12 (`runs/2026-09-30-check-tool/`) is laid out as run 11. Arm B's
# treatment is the tool paragraph of its prompt and the check command its
# instructions name, so every clause of that paragraph is a marker, and so is
# the command itself.
RUN12 = Path(__file__).resolve().parent / "runs" / "2026-09-30-check-tool"
RUN13 = Path(__file__).resolve().parent / "runs" / "2026-09-30-check-forms"
# Run 14 is laid out as run 13; its arm set exists once its prompts are built.
RUN14 = Path(__file__).resolve().parent / "runs" / "2026-09-30-blocked-serial"


def squash(text: str) -> str:
    """Whitespace collapsed, JSON's escaped newlines included, so a quote
    re-wrapped or on one line still matches."""
    return " ".join(text.replace("\\n", " ").split())


def treatment_clauses(run: Path = RUN11, text: str | None = None) -> tuple[str, ...]:
    """Arm B's treatment text (run 11's paragraph by default), cut at sentence
    and clause punctuation into pieces of at least 20 characters that never
    occur in arm A's prompt."""
    text = squash(text if text is not None else (run / "arm-b-paragraph.md").read_text())
    arm_a = squash((run / "arm-a" / "prompt-firth.md").read_text())
    pieces = {c.strip().rstrip(".") for c in re.split(r"[.,:;]\s", text)}
    return tuple(sorted(c for c in pieces if len(c) >= 20 and c not in arm_a))


ARM_SETS["run11"]["arm-b"] = (None, ARM_SETS["run11"]["arm-b"][1] + treatment_clauses())


def tool_paragraph(run: Path = RUN12) -> str:
    """The paragraph of run 12's arm B prompt that arm A's does not have."""
    a = (run / "arm-a" / "prompt-firth.md").read_text().split("\n")
    return "\n".join(line for line in (run / "arm-b" / "prompt-firth.md").read_text().split("\n")
                     if line not in a)


if (RUN12 / "arm-b" / "prompt-firth.md").is_file():
    ARM_SETS["run12"] = {"arm-a": (None, ("arm-a/",)),
                         "arm-b": (None, ("arm-b/", "harness.py check")
                                   + treatment_clauses(RUN12, tool_paragraph()))}
if (RUN13 / "arm-b" / "prompt-firth.md").is_file():
    ARM_SETS["run13"] = {"arm-a": (None, ("arm-a/",)),
                         "arm-b": (None, ("arm-b/", "harness.py check")
                                   + treatment_clauses(RUN13, tool_paragraph(RUN13)))}
if (RUN14 / "arm-b" / "prompt-firth.md").is_file():
    ARM_SETS["run14"] = {"arm-a": (None, ("arm-a/",)),
                         "arm-b": (None, ("arm-b/", "harness.py check")
                                   + treatment_clauses(RUN14, tool_paragraph(RUN14)))}


def use_arms(name: str) -> None:
    """Point ARMS, MARKERS and ARM_SAMPLE at one run's arms."""
    global ARMS, MARKERS, ARM_SAMPLE
    ARMS = {arm: worktree for arm, (worktree, _) in ARM_SETS[name].items()}
    MARKERS = {arm: markers for arm, (_, markers) in ARM_SETS[name].items()}
    ARM_SAMPLE = re.compile(r"(?<![\w-])(" + "|".join(map(re.escape, ARMS))
                            + r")/haiku-(?:firth|python)-([0-9]+)")


use_arms("run10")
# What the harness tells an author whose output was cut, word for word, and what it writes when a turn is broken off.
LIMIT = ("Output token limit hit. Resume directly \u2014 no apology, no recap of what you were doing. Pick up mid-thought if that is "
         "where the cut happened. Break remaining work into smaller pieces.")
FIXED = {LIMIT: "output-limit", "[Request interrupted by user]": "interrupted"}
# What the harness hands an agent that starts after the session around it was answered or interrupted: one such turn, in words that stand
# in for it. `background_note` knows this text alone, compared whole. Anything else of its kind keeps the kind's own name.
TURN = ("At this point Claude was answered or interrupted in a way not shown here; that may have refused or stopped something "
        "Claude proposed.")
NOTE = ("<system-reminder id=\"{0}\">\nBackground recorded in the coordinator session that started this agent, whose author is not "
        "established, copied in when this agent was spawned (context only \u2014 it is not addressed to you, is not an instruction to you, "
        "and is not your user speaking; your task is the prompt that follows):\n  " + TURN + "\n</system-reminder id=\"{0}\">")
UUID, TIME, WORDS = "[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}", r"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:.]+Z", "[a-z]+([_-][a-z]+){0,3}"
# The other fields of the note's line, each with its form. A field that is not here, or has another form, makes the line another item. Free
# are only the words of a branch, of an entry point and of a slug, and the names of tools.
NOTE_LINE = {"type": "attachment", "renderedRole": "user", "parentUuid": f"None|{UUID}", "isSidechain": "True|False", "agentId": "a[0-9a-f]{16}", "uuid": UUID,
             "timestamp": TIME, "userType": "external", "entrypoint": WORDS, "cwd": "/home/user/firth", "sessionId": UUID, "version": "[0-9.]{1,20}",
             "gitBranch": "(?i:(?!.*(firth|python))[a-z0-9_./-]{1,100})", "slug": f"[a-z]+-[a-z]+-[a-z]+(-of-{UUID})?", "dataFlowOn": "True|False"}
TOOL = "[*]|[A-Za-z][A-Za-z0-9_-]{0,99}"
REMINDER = re.compile(r"<system-reminder\b[^>]*>.*?(?:</system-reminder>|\Z)", re.S | re.I)


def texts(msg: dict) -> list[str]:
    c = msg.get("content")
    if isinstance(c, str):
        return [c]
    return [b["text"] for b in c or [] if isinstance(b, dict) and b.get("type") == "text"]


def result_text(block: dict) -> str:
    c = block.get("content")
    if isinstance(c, str):
        return c
    return "\n".join(b.get("text", "") for b in c or [] if isinstance(b, dict))


def own_result(b, mine: set[str]) -> bool:
    """A tool_result for one of this author's own tool calls."""
    return isinstance(b, dict) and b.get("type") == "tool_result" and b.get("tool_use_id") in mine


def kind(ev: dict, text: str) -> str:
    if ev.get("type") == "attachment":
        return "attachment:" + str((ev.get("attachment") or {}).get("type"))
    if not ev.get("message"):  # a line of the harness's own, which `other` would not tell from the next kind
        return "event:" + str(ev.get("type"))
    if text.startswith("[handback-send-enforce]"):
        return "handback-enforce"
    if text.startswith("[Your previous response"):
        return "nudge"
    if text.startswith("<system-reminder>"):
        return "system-reminder"
    if text.startswith("This session is being continued"):
        return "compaction"
    return FIXED.get(text.strip(), "other")


def is_note(ev: dict) -> bool:
    """Whether a line is the harness's note with exactly NOTE in it. The item and what was shown are compared whole, but for the two ids, the
    time and the id of the reminder, and those by their form. The other fields of the line are compared by their form (NOTE_LINE)."""
    item = ev.get("attachment")
    if ev.get("type") != "attachment" or not isinstance(item, dict):
        return False
    any_ = {k: str(item.get(k)) for k in ("source_uuid", "timestamp", "reminderId")}
    any_["lineage"] = str(item["forwardedIntent"].get("lineage")) if isinstance(item.get("forwardedIntent"), dict) else ""
    limits = ev.get("toolLimits", {})
    return (all(re.fullmatch(form, any_[k]) for k, form in (("source_uuid", UUID), ("lineage", UUID), ("timestamp", TIME), ("reminderId", "[0-9a-f]{16}")))
            and item == {"type": "queued_command", "prompt": TURN, "source_uuid": any_["source_uuid"], "origin": {"kind": "unclassified"},
                         "timestamp": any_["timestamp"], "isMeta": True, "forwardedIntent": {"lineage": any_["lineage"], "source": "unattributed"},
                         "reminderId": any_["reminderId"]}
            and ev.get("rendered") == [{"content": NOTE.format(any_["reminderId"])}]
            and all(k in NOTE_LINE and not isinstance(v, (dict, list)) and re.fullmatch(NOTE_LINE[k], str(v))
                    for k, v in ev.items() if k not in ("attachment", "rendered", "toolLimits"))
            and isinstance(limits, dict) and set(limits) <= {"tools", "disallowedTools"}
            and all(isinstance(names, list) and all(isinstance(t, str) and re.fullmatch(TOOL, t) for t in names) for names in limits.values()))


def background_note(events: list[dict]) -> int | None:
    """The number of the line with the harness's note, if exactly one line of the log is such a note. Two record two turns, and are ruled on."""
    lines = [n for n, ev in enumerate(events, 1) if is_note(ev)]
    return lines[0] if len(lines) == 1 else None


def crossing(body: str, sample: str | None, label: str | None, arm: str | None) -> dict:
    """What in `body` names a sample, author, arm or task other than this one."""
    m = SAMPLE.search(sample or "")
    own_n = m[1] if m else None  # a scored-tier name such as `sonnet-firth-2` has no Haiku number
    found = {
        "names": sorted({n for n in SAMPLE.findall(body) if n != own_n}),
        "sample_names": sorted({n for n in SAMPLE_NAME.findall(body) if n != sample}),
        "arm_samples": sorted({f"{c}/{n}" for c, n in ARM_SAMPLE.findall(body)
                               if (c, n) != (arm, own_n)}),
        # The other arm's commit anywhere, or any path into its worktree's
        # eval tree, where the samples, prompts and harness live (run 10), or
        # into its run directory (run 11).
        "other_arm": sorted({k for c, ks in MARKERS.items() if c != arm
                             for k in ks if k in body or k in squash(body)}) if arm else [],
        "labels": sorted({l for l in LABEL.findall(body) if l != label}),
        "task_paths": sorted(set(TASKS.findall(body))),
    }
    return {k: v for k, v in found.items() if v}


def mentions(body: str, arm: str | None) -> list[str]:
    """The other arm's worktree named with no path into it: the harness lists
    directory-scoped skills and the session's working directory by worktree
    name. Listed for every item, not counted as crossing, since it carries no
    sample's content; a path into the worktree's eval tree is (above)."""
    return sorted({w for c, w in ARMS.items() if c != arm and w and w in body}) if arm else []


def scan(events: list[dict], sample: str | None, label: str | None = None,
         arm: str | None = None) -> dict:
    mine: set[str] = set()
    items, cross, note = [], [], background_note(events)

    def record(line_no, ev, k, body, whole=""):
        item = {"line": line_no, "at": ev.get("timestamp"), "kind": k, "chars": len(body)}
        named = mentions(body, arm)
        if named:
            item["other_arm_worktree_named"] = named
        found = crossing(whole or body, sample, label, arm)
        if found:
            item.update(cross_sample=True, excerpt=body[:600], **found)
            cross.append(item)
        items.append(item)

    for line_no, ev in enumerate(events, 1):
        msg = ev.get("message") or {}
        if ev.get("type") == "assistant":
            for b in msg.get("content") or []:
                if isinstance(b, dict) and b.get("type") == "tool_use":
                    mine.add(b.get("id"))
            continue
        if msg.get("role") == "user":
            c = msg.get("content")
            blocks = [{"type": "text", "text": c}] if isinstance(c, str) else c if isinstance(c, list) else [c]
            results = [b for b in blocks if own_result(b, mine)]
            # The author fetched these, but the harness can add text inside
            # a result (a <system-reminder> in a Read), so each reminder is
            # listed as injected and the whole result is scanned too.
            for b in results:
                text = result_text(b)
                for r in REMINDER.findall(text):
                    record(line_no, ev, "tool_result:system-reminder", r)
                found = crossing(text, sample, label, arm)
                if found or mentions(text, arm):
                    record(line_no, ev, "tool_result", text)
            # Whatever else stands in the line, beside a result or a message of the eval session too.
            rest, sent = [b for b in blocks if b not in results], False
            said, others = [], [b for b in rest if not (isinstance(b, dict) and b.get("type") == "text")]
            # What stands beside the text of a block, or beside a result in its own block, is no message and no result.
            beside = [{k: v for k, v in b.items() if k not in ("type", *(("text",) if b not in results else ("tool_use_id", "content", "is_error")))}
                      for b in blocks if b not in others]
            for text in (str(b.get("text")) for b in rest if b not in others):
                if text.startswith(OURS):
                    sent, text = True, text.partition(DONE)[2].removeprefix(TAIL)
                said.append(text.strip() and text)
            others += filter(None, beside)
            body = "\n".join([t for t in said if t] + ([json.dumps(others)] if others else []))
            if not body and (results or sent):
                continue
            body = body or json.dumps(c)
        else:
            # A line of the harness's own is scanned whole: what it holds has no fixed place.
            body = json.dumps(ev.get("attachment") or ev.get("content") or ev)
        if body:
            # Other fields of an attachment's line, such as `rendered`, can hold what the author was shown.
            record(line_no, ev, "background-note" if line_no == note else kind(ev, body), body, json.dumps(ev) if ev.get("type") == "attachment" else "")
    return {"note": "Everything put into this author's context that it did not fetch itself: "
                    "the eval session's own instructions and the author's own tool results are "
                    "left out, except for reminders the harness added inside a result, and "
                    "every result is also scanned. cross_sample marks an item naming another "
                    "sample (by number, or by arm and number), the other arm's commit or "
                    "worktree, another author's label, or another task's files.",
            "sample": sample, "arm": arm, "compactions": compactions(events),
            "injected": items, "cross_sample": cross,
            "other_arm_worktree_named": sorted({i["kind"] for i in items
                                                if i.get("other_arm_worktree_named")})}


COMPACTED = "This session is being continued from a previous conversation"


def compactions(events: list[dict]) -> list[str]:
    """When the harness compacted this author's context (S7 run 14 reports the
    count per arm): the times of the user-type events that open with its
    continuation summary."""
    out = []
    for ev in events:
        c = (ev.get("message") or {}).get("content")
        if ev.get("type") == "user" and isinstance(c, str) and c.startswith(COMPACTED):
            out.append(ev.get("timestamp"))
    return out


def self_test() -> None:
    def log(*evs):
        return list(evs)

    base = log(
        {"type": "user", "timestamp": "t0",
         "message": {"role": "user", "content": OURS[0] + " write your answer"}},
        {"type": "assistant", "timestamp": "t1",
         "message": {"role": "assistant",
                     "content": [{"type": "tool_use", "id": "x1", "name": "Read", "input": {}}]}},
        {"type": "user", "timestamp": "t2",
         "message": {"role": "user", "content": [{"type": "tool_result", "tool_use_id": "x1"}]}},
    )
    clean = scan(base, "haiku-firth-3")
    # Run 14's task_status line names another author as `s2-B7`; the
    # author's own label is not a crossing.
    r14 = 'Run 14 author s2-B7 is running'
    assert crossing(r14, "haiku-firth-12", "s1-A11", "arm-a")["labels"] == ["s2-B7"]
    assert "labels" not in crossing(r14, "haiku-firth-7", "s2-B7", "arm-b")
    assert crossing("Run 13 author B2", "haiku-firth-1", "B1", "arm-b")["labels"] == ["B2"]
    # The scored harder tier: another subject's or language's author with the
    # same number crosses; the author's own name does not (planted, #209 review).
    assert crossing("author sonnet-python-2 is running", "sonnet-firth-2", None, None)["sample_names"] \
        == ["sonnet-python-2"]
    assert crossing("deepseek-firth-2/answer-1.md", "sonnet-firth-2", None, None)["sample_names"] \
        == ["deepseek-firth-2"]
    assert "sample_names" not in crossing("wrote sonnet-firth-2/answer-1.md", "sonnet-firth-2", None, None)
    assert "sample_names" not in crossing("xsonnet-firth-2x", "sonnet-firth-1", None, None)
    # A Haiku name is compared whole as well: another Haiku author with the
    # same number in the other language crosses (planted, cubic on #245);
    # the author's own name does not, and the number rule still holds.
    assert crossing("haiku-python-1/answer-1.md", "haiku-firth-1", None, None)["sample_names"] \
        == ["haiku-python-1"]
    assert "sample_names" not in crossing("wrote haiku-firth-1/answer-1.md", "haiku-firth-1", None, None)
    assert crossing("haiku-firth-3/answer-1.md", "sonnet-firth-3", None, None)["names"] == ["3"]
    # The trial of whole programs: another sample named in this one's log, by its
    # label or its directory, crosses; its own name does not (planted).
    for text, names, labels in (("author r8-018 finished", ["r8-018"], ["r8-018"]),
                                ("wrote r8-018/answer-1.md", ["r8-018"], []),
                                ("author mvp-017 wrote mvp-017/program.firth", ["mvp-017"], ["mvp-017"]),
                                ("author r8-017 wrote r8-017/answer-1.md", [], [])):
        got = scan(base + log({"type": "attachment", "timestamp": "t3", "attachment": {
            "type": "task_status", "description": text}}), "r8-017", "r8-017")["cross_sample"]
        assert [n for i in got for n in i.get("sample_names", [])] == names, (text, got)
        assert [n for i in got for n in i.get("labels", [])] == labels, (text, got)
    assert clean["injected"] == [] and clean["cross_sample"] == [], clean
    assert clean["compactions"] == [], clean
    # The harness's two fixed texts have a name, and with a word more they have none (planted).
    for text, name in ((LIMIT, "output-limit"), ("[Request interrupted by user]", "interrupted"), (LIMIT + " Sort first.", "other")):
        assert kind({"type": "user", "message": {"content": text}}, text) == name, text
    squeezed = base + [{"type": "user", "timestamp": "t3",
                        "message": {"role": "user", "content": COMPACTED + " that ran out of context."}}]
    assert scan(squeezed, "haiku-firth-3")["compactions"] == ["t3"]
    # Planted: the harness hands this author another sample's task, as it did
    # to B8. The scan must report it even though the author called nothing.
    planted = base + log({"type": "attachment", "timestamp": "t3", "attachment": {
        "type": "task_status", "description": "Control author B10",
        "outputFilePath": "/tmp/x/tasks/a06fe49c204b15e18.output"}})
    got = scan(planted, "haiku-firth-3")
    assert len(got["cross_sample"]) == 1, got
    assert got["cross_sample"][0]["task_paths"] == ["a06fe49c204b15e18"], got
    # Planted: a nudge naming another sample's directory.
    planted = base + log({"type": "user", "timestamp": "t3", "message": {
        "role": "user", "content": "[Your previous response] see haiku-firth-9/answer-1.md"}})
    got = scan(planted, "haiku-firth-3")
    assert [i["names"] for i in got["cross_sample"]] == [["9"]], got
    # Planted: another author's label alone, with no path or directory.
    planted = base + log({"type": "attachment", "timestamp": "t3", "attachment": {
        "type": "task_status", "description": "Control author B10", "status": "running"}})
    got = scan(planted, "haiku-firth-3", "A3")
    assert [i["labels"] for i in got["cross_sample"]] == [["B10"]], got
    # This author's own label is not another sample.
    planted = base + log({"type": "attachment", "timestamp": "t3", "attachment": {
        "type": "task_status", "description": "Control author A3", "status": "running"}})
    assert scan(planted, "haiku-firth-3", "A3")["cross_sample"] == []
    # Planted: the same sample number in the other arm, as an attachment.
    planted = base + log({"type": "attachment", "timestamp": "t3", "attachment": {
        "type": "file", "filename": "/home/user/firth-v9/eval/s7/runs/x/8ea4a1d/haiku-firth-3/answer-1.md"}})
    got = scan(planted, "haiku-firth-3", "A3", "4c379e0")
    assert got["cross_sample"] and got["cross_sample"][0]["arm_samples"] == ["8ea4a1d/3"], got
    # This arm's own sample path is not flagged.
    planted = base + log({"type": "attachment", "timestamp": "t3", "attachment": {
        "type": "file", "filename": "/home/user/firth-r8/eval/s7/runs/x/4c379e0/haiku-firth-3/answer-1.md"}})
    assert scan(planted, "haiku-firth-3", "A3", "4c379e0")["cross_sample"] == []
    # Planted: a path into the other arm's worktree with no sample in it.
    planted = base + log({"type": "attachment", "timestamp": "t3", "attachment": {
        "type": "file", "filename": "/home/user/firth-v9/eval/s7/harness.py"}})
    got = scan(planted, "haiku-firth-3", "A3", "4c379e0")
    assert got["cross_sample"] and got["cross_sample"][0]["other_arm"] == ["firth-v9/eval"], got
    # The other arm's worktree named with no path into it (a scoped skill) is
    # listed, not flagged.
    planted = base + log({"type": "attachment", "timestamp": "t3", "attachment": {
        "type": "skill_listing", "content": "- firth-v9:cairn-dev (scoped to firth-v9/)"}})
    got = scan(planted, "haiku-firth-3", "A3", "4c379e0")
    assert got["cross_sample"] == [] and got["other_arm_worktree_named"] == ["attachment:skill_listing"], got
    # Planted: text the harness put inside the author's own Read result.
    planted = [dict(e) for e in base]
    planted[2] = {"type": "user", "timestamp": "t2", "message": {"role": "user", "content": [
        {"type": "tool_result", "tool_use_id": "x1", "content":
         "prompt text\n<system-reminder>author B10 wrote haiku-firth-9/answer-1.md</system-reminder>"}]}}
    got = scan(planted, "haiku-firth-3", "A3", "4c379e0")
    assert [i["kind"] for i in got["cross_sample"]] == ["tool_result:system-reminder", "tool_result"], got
    # A reminder inside a result that names nothing else is listed, not flagged.
    planted[2]["message"]["content"][0]["content"] = "x<system-reminder>be careful</system-reminder>"
    got = scan(planted, "haiku-firth-3", "A3", "4c379e0")
    assert got["cross_sample"] == [] and [i["kind"] for i in got["injected"]] == ["tool_result:system-reminder"]
    # Run 11: both arms in one worktree, named by run directory.
    use_arms("run11")
    other = {"type": "attachment", "timestamp": "t3", "attachment": {"type": "file", "filename":
             "/home/user/firth-r11/eval/s7/runs/2026-09-29-locals-guide/arm-b/haiku-firth-3/answer-1.md"}}
    got = scan(base + log(other), "haiku-firth-3", "A3", "arm-a")
    assert got["cross_sample"] and got["cross_sample"][0]["arm_samples"] == ["arm-b/3"], got
    assert got["cross_sample"][0]["other_arm"] == ["arm-b/"], got
    # Planted: the other arm's prompt, with no sample in the path.
    other["attachment"]["filename"] = "/home/user/firth-r11/eval/s7/runs/x/arm-b/prompt-firth.md"
    got = scan(base + log(other), "haiku-firth-3", "A3", "arm-a")
    assert got["cross_sample"] and got["cross_sample"][0]["other_arm"] == ["arm-b/"], got
    # Planted: arm B's paragraph file, or its text with no path, shown to arm A.
    other["attachment"]["filename"] = "/home/user/firth-r11/eval/s7/runs/x/arm-b-paragraph.md"
    got = scan(base + log(other), "haiku-firth-3", "A3", "arm-a")
    assert got["cross_sample"] and got["cross_sample"][0]["other_arm"] == ["arm-b-paragraph"], got
    other["attachment"]["filename"] = "note: Prefer names to stack shuffling. Open each word"
    got = scan(base + log(other), "haiku-firth-3", "A3", "arm-a")
    assert got["cross_sample"] and got["cross_sample"][0]["other_arm"] == [
        "Prefer names to stack shuffling"], got
    # Planted: a later excerpt alone, re-wrapped across lines (Codex, on #184).
    other["attachment"]["filename"] = "hint: leave a name unused\ninstead of `drop`"
    got = scan(base + log(other), "haiku-firth-3", "A3", "arm-a")
    assert got["cross_sample"] and got["cross_sample"][0]["other_arm"] == [
        "leave a name unused instead of `drop`"], got
    # Every clause is a marker, and none of them is in arm A's own prompt.
    clauses = treatment_clauses()
    assert len(clauses) >= 8, clauses
    arm_a = squash((RUN11 / "arm-a" / "prompt-firth.md").read_text())
    assert not any(c in arm_a for c in clauses)
    assert all(c in squash((RUN11 / "arm-b" / "prompt-firth.md").read_text()) for c in clauses)
    # Arm B's own paragraph, in its own prompt, is not flagged for arm B.
    assert scan(base + log(other), "haiku-firth-3", "B3", "arm-b")["cross_sample"] == []
    # This arm's own files are not flagged.
    other["attachment"]["filename"] = "/x/runs/y/arm-a/haiku-firth-3/repair-1.md arm-a/prompt-firth.md"
    assert scan(base + log(other), "haiku-firth-3", "A3", "arm-a")["cross_sample"] == []
    # Run 12: arm B's check tool, named or quoted, shown to arm A is flagged;
    # arm B's own tool text is not flagged for arm B.
    if "run12" in ARM_SETS:
        use_arms("run12")
        for text in ("python3 /home/user/firth-r12/eval/s7/harness.py check --lang firth x.md",
                     "note: It does not run your programs."):
            other["attachment"]["filename"] = text
            got = scan(base + log(other), "haiku-firth-3", "A3", "arm-a")
            assert got["cross_sample"] and got["cross_sample"][0]["other_arm"], (text, got)
            assert scan(base + log(other), "haiku-firth-3", "B3", "arm-b")["cross_sample"] == []
        prompt_b = squash((RUN12 / "arm-b" / "prompt-firth.md").read_text())
        prompt_a = squash((RUN12 / "arm-a" / "prompt-firth.md").read_text())
        markers = ARM_SETS["run12"]["arm-b"][1]
        assert len(markers) >= 6 and all(m in prompt_b for m in markers[1:])
        assert not any(m in prompt_a for m in markers)
    # Run 13: the same, with run 13's paragraph, whose added sentence is a
    # marker too.
    if "run13" in ARM_SETS:
        use_arms("run13")
        for text in ("python3 /home/user/firth-r13/eval/s7/harness.py check --lang firth x.md",
                     "note: so run it exactly as written."):
            other["attachment"]["filename"] = text
            got = scan(base + log(other), "haiku-firth-3", "A3", "arm-a")
            assert got["cross_sample"] and got["cross_sample"][0]["other_arm"], (text, got)
            assert scan(base + log(other), "haiku-firth-3", "B3", "arm-b")["cross_sample"] == []
        # The harness's status line about another author is flagged in both
        # arms (run 12's B5, B6 and A10 got them).
        for label in ("A3", "B3"):
            got = scan(base + log({"type": "attachment", "timestamp": "t2", "attachment": {
                "type": "task_status", "description": "Run 13 author B7", "status": "running"}}),
                "haiku-firth-3", label, "arm-" + label[0].lower())
            assert got["cross_sample"], (label, got)
        markers = ARM_SETS["run13"]["arm-b"][1]
        assert not any(m in squash((RUN13 / "arm-a" / "prompt-firth.md").read_text()) for m in markers)
    use_arms("run10")
    # A tool result for a call this author never made is not its own.
    planted = base + log({"type": "user", "timestamp": "t3", "message": {
        "role": "user", "content": [{"type": "tool_result", "tool_use_id": "other"}]}})
    assert len(scan(planted, "haiku-firth-3")["injected"]) == 1
    # A line that is neither a message nor an attachment is listed by its type.
    planted = base + log({"type": "data-flow-records", "records": []}, {"type": "system", "content": "x"})
    assert [i["kind"] for i in scan(planted, "haiku-firth-3")["injected"]] == [
        "event:data-flow-records", "event:system"]
    # Its text is scanned wherever it stands in the line.
    planted = base + log({"type": "data-flow-records", "records": [{"text": "wrote haiku-firth-8/answer-1.md"}]})
    assert len(scan(planted, "haiku-firth-3")["cross_sample"]) == 1
    # And so are the other fields of an attachment's line.
    planted = base + log({"type": "attachment", "attachment": {"type": "x"}, "rendered": [{"content": "wrote haiku-firth-8/answer-1.md"}]})
    assert len(scan(planted, "haiku-firth-3")["cross_sample"]) == 1
    # The author's own instructions and results stay out of the list.
    assert scan(base + base, "haiku-firth-3")["injected"] == []
    print("self-test ok")


def main() -> int:
    cli = argparse.ArgumentParser(description=__doc__,
                                  formatter_class=argparse.RawDescriptionHelpFormatter)
    cli.add_argument("log", type=Path, nargs="?")
    cli.add_argument("--sample", help="this author's sample directory name, e.g. haiku-firth-8")
    cli.add_argument("--label", help="this author's own label, e.g. B8 (from 'Control author B8')")
    cli.add_argument("--arm-set", choices=sorted(ARM_SETS), default="run10",
                     help="which run's arms --arm names (default run10)")
    cli.add_argument("--arm", choices=sorted({a for s in ARM_SETS.values() for a in s}),
                     help="this author's arm: a commit (run10) or run directory (run11)")
    cli.add_argument("--no-excerpt", action="store_true",
                     help="leave out the text of a crossing item, for a record that is to be published")
    cli.add_argument("--self-test", action="store_true")
    a = cli.parse_args()
    use_arms(a.arm_set)
    if a.arm and a.arm not in ARMS:
        cli.error(f"--arm {a.arm} is not an arm of {a.arm_set}")
    # Without --arm nothing counts as the other arm, so a run 11 scan that
    # omitted it would pass a sample shown the other arm's prompt (Codex, on #184).
    if a.arm_set != "run10" and not a.self_test and not a.arm:
        cli.error(f"--arm-set {a.arm_set} needs --arm ({' or '.join(sorted(ARMS))})")
    if a.self_test:
        self_test()
        return 0
    events = [json.loads(l) for l in a.log.read_text().split("\n") if l.strip()]
    out = scan(events, a.sample, a.label, a.arm)
    word = lambda t: t if t is None or isinstance(t, str) and re.fullmatch(r"[\w:.+-]{1,40}", t, re.A) else "(not a word)"
    if a.no_excerpt:
        out["compactions"] = [word(t) for t in out["compactions"]]
    for item in out["injected"] if a.no_excerpt else ():
        item.pop("excerpt", None)
        item["at"] = word(item["at"])
        if not re.fullmatch(r"[\w:.-]{1,60}( [0-9]+)?", item["kind"], re.A):
            item["kind"] = "(not a word)"
    print(json.dumps(out, indent=1, ensure_ascii=False))
    for item in out["cross_sample"]:
        print(f"CROSS-SAMPLE line {item['line']} {item['kind']} {item['at']}", file=sys.stderr)
    return 1 if out["cross_sample"] else 0


if __name__ == "__main__":
    raise SystemExit(main())
