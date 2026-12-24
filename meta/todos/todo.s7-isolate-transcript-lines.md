---
node: firth.toolchain.agent
status: open
created: 2026-12-24
---

# `isolate.py` cuts a transcript at separators that are not newlines

`audit_file` in `eval/s7/isolate.py` reads a transcript with `splitlines()`. A
JSON line may hold U+2028, U+2029 or U+0085 as it is, and Python cuts the line there,
so the audit ends with a JSON error and not with a verdict. The other
readers of a log cut at `\n` alone since the R8 runner's fixes. No run was
affected: the harness of the isolated author writes its own transcripts, and
the trial for R8 does not use `audit_file`.

## Acceptance criteria

- `audit_file` cuts at `\n` alone. A planted transcript with a raw U+2028 inside a
  forbidden call is flagged, and fails to parse with the old line.
