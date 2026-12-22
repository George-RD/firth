---
node: firth.toolchain.elaborator
status: open
created: 2026-12-22
---

## Goal

Erasing deeply nested quotations takes time that grows quickly with the
nesting. A quotation body is tried with no values below it, then with one
more each time it runs out, and each try erases the quotations inside it
again. A generated program of a few hundred words, with quotations nested
several deep, took 35 s to elaborate (14 s before arguments that take more
values than declared were counted).

## Acceptance criteria

- The number of values a body takes is found without erasing the quotations
  inside it again for each try.
- The programs accepted and the code given for them do not change, shown by
  comparing `firthElaborate` before and after on the repository's programs
  and on `check_locals_erasure.py --callbacks`.
