#!/usr/bin/env python3
"""Audit an author of whole programs: `audit_subagent.py`, with the feedback this
tier's authors were shown (`programs.repair`) and with only the last successful
write of each answer file compared with the kept copy (`dec.r8-trial-readings`).

    audit.py LOG.jsonl --prompt P --dir D --rounds 1 --lang L [--kept K] > transcript.json
"""
from __future__ import annotations

import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
sys.path.insert(0, str(HERE))
import audit_subagent  # noqa: E402
import programs  # noqa: E402

ALLOWED = ("--prompt", "--dir", "--kept", "--rounds", "--lang")


def main() -> int:
    # Any other option, however spelt, could turn on an allowance these authors
    # do not have, so it is refused, as in `harder/audit.py`.
    for a in sys.argv[1:]:
        if a.startswith("-") and a.split("=", 1)[0] not in ALLOWED:
            raise SystemExit(f"{a}: this audit takes only {', '.join(ALLOWED)}")
    audit_subagent.repair = programs.repair
    sys.argv.append("--last-write")
    return audit_subagent.main()


if __name__ == "__main__":
    raise SystemExit(main())
