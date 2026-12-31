---
node: firth.toolchain.agent
status: open
created: 2026-12-31
---

# A release that people without Lean and Rust can download

## Goal

Somebody who has neither Lean nor Rust downloads one archive from a release of this
repository, unpacks it and uses `firth check`, `run`, `test` and `build`. This is the
"pinned release installation" that `todo.language-20-agent-workflow` leaves open.

## Done

`tools/release/make_archive.py` makes the archive from a commit,
`tools/release/check_archive.py` tries one with no Lean, Rust or Python in the path, and
`.github/workflows/archive.yml`, started by hand, does both for Linux on x86-64 and macOS
on arm64 and keeps the archives with the run. `firth` finds its library and its VM beside
itself (`installed` in `src/agent/FirthCliTest.lean`).

## Open

- **The first run of the workflow.** It can be started only once it is on `main`. Until
  then nothing of it has run, and no archive for macOS has been made or tried.
- **A release.** The maintainer decides whether and when. No release or tag exists.
  `firth --version` says 0.1.0 whatever the commit; a release needs a rule for the number.
- **Licences, for the maintainer to decide.** Lean links GMP
  statically into `firth`, and GMP is under the LGPL 3 (or the GPL 2). Section 8 of the
  PRD says that nothing GPL is linked. The archive has the texts, a notice for GMP, where GMP's
  source is and how to link another GMP. Whether a link to gmplib.org is enough, or GMP's
  source should lie beside the release, is a question for somebody who knows the law.
  The same section promises MIT or Apache-2.0 for the standard library and the runtime,
  as `src/runtime/vm/Cargo.toml` says, and the repository has only the text of
  Apache-2.0.
- **Signing on macOS.** The commands have an ad-hoc signature and are not notarised, so
  macOS refuses them when a browser downloaded the archive, until its quarantine
  attribute is removed (the archive's README says how; not tried). Signing needs an
  Apple developer account.
- **Older systems.** The Linux archive needs glibc 2.34, because of `firth-vm`; `firth`
  itself needs 2.17. Older macOS than the runner's was not tried.
- **Not made:** Windows, Linux on arm64, macOS on x86-64, a Linux with musl.
- **The guides.** `docs/getting-started.md` has only the build from source. It and the
  agent guide are inputs of the S7 trial, so they were not changed with the archive.
