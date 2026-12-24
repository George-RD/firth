#!/usr/bin/env python3
"""Audit an author of whole programs: `audit_subagent.py`, with the feedback this
tier's authors were shown (`programs.repair`) and with only the last successful
write of each answer file compared with the kept copy (`dec.r8-trial-readings`). A
call that is not allowed is kept as the tool's name and the SHA-256 of its input,
since the input can hold anything (`dec.r8-kept-logs`).

    audit.py LOG.jsonl --prompt P --dir D --rounds 1 --lang L [--kept K] > transcript.json
"""
from __future__ import annotations

import json
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
sys.path.insert(0, str(HERE))
import audit_subagent  # noqa: E402
import extract  # noqa: E402
import programs  # noqa: E402

ALLOWED = ("--prompt", "--dir", "--kept", "--rounds", "--lang")

full_audit = audit_subagent.audit


def audit(*args, **more) -> tuple[dict, list[str]]:
    log, bad = full_audit(*args, **more)
    for call in log["tool_calls"]:
        call.update({k: extract.word(call[k]) for k in ("at", "offset", "limit") if k in call})
        if "input" in call and call["tool"] != "SubagentHandback":
            shown = f"{call['tool']}: {json.dumps(call['input'])[:200]}"
            call["tool"], call["input"] = extract.tool(call["tool"]), extract.digest(call["input"])
            bad[bad.index(shown)] = f"{call['tool']}: an input with the SHA-256 {call['input']['sha256']}"
    log["models"] = [m if m == "<synthetic>" else extract.word(m) for m in log["models"]]
    log.update({k: extract.word(log[k]) for k in ("started", "finished")})
    return log, bad


def main() -> int:
    # Any other option, however spelt, could turn on an allowance these authors
    # do not have, so it is refused, as in `harder/audit.py`.
    for a in sys.argv[1:]:
        if a.startswith("-") and a.split("=", 1)[0] not in ALLOWED:
            raise SystemExit(f"{a}: this audit takes only {', '.join(ALLOWED)}")
    audit_subagent.repair = programs.repair
    audit_subagent.audit = audit
    sys.argv.append("--last-write")
    return audit_subagent.main()


if __name__ == "__main__":
    raise SystemExit(main())
