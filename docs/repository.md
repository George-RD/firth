# The repository

For people and agents who change Firth. The rules for a change are in
[AGENTS.md](../AGENTS.md), and the goals and the order of work in the
[roadmap](roadmap.md).

## Build and test

Pins: Lean `leanprover/lean4:v4.30.0`, Rust `1.93.0`, Python `3.11` or newer.

```sh
lake build
lake test
(cd src/runtime/vm && \
  rustfmt --edition 2024 --check $(find src tests examples -name '*.rs') && \
  cargo clippy --locked --all-targets -- -D warnings && cargo test --locked)
python3 tools/loop/mvp_agent_gate.py
python3 tools/loop/check_language_examples.py
python3 examples/programs/check_programs.py
```

`lake build` builds everything, with the proofs and the tests; `lake build firth`
builds the `firth` command alone. For changes to Lean definitions, also run the
proof-pin checks in [AGENTS.md](../AGENTS.md). Do not rewrite expected results or
proof pins to conceal a failing gate. `.github/workflows/ci.yml` is the full list
of checks.

## Layout

| Path | Purpose |
| --- | --- |
| `src/elaborator/` | Lean source parser, checking and erasure |
| `src/compiler/` | Checked-kernel to target compiler |
| `src/interpreter/` | Reference execution and kernel metatheory |
| `src/runtime/vm/` | Rust VM, image lifecycle and target contract |
| `src/agent/` | The `firth` command, and structured diagnostic and elaboration adapters |
| `src/exports/`, `src/proofs/` | Kernel programs exported to Lean, and Lean proofs about them |
| `src/prooftests/` | Contracts the proof audit must accept or refuse |
| `src/diffharness/` | Differential compiler-versus-reference testing |
| `stdlib/` | Standard library written in Firth |
| `examples/programs/` | Example programs with expected results |
| `examples/io/` | Short programs with input and output |
| `examples/tools/` | Larger command-line programs, each with a specification |
| `examples/library/` | Programs that run the generic words of the standard library, for its tests |
| `examples/inventory/` | The inventory allocator (the first real consumer) |
| `examples/mvp/` | Authored corpus and executable regression examples |
| `examples/kernel/`, `examples/s5/` | Kernel values and an earlier demonstration, used by the tests |
| `eval/s7/` | The S7 authoring eval |
| `docs/` | Getting started, the agent guide, the status and the roadmap |
| `tools/loop/` | The older Python runner (`firth_run.py`) and the product checks |
| `tools/release/` | Makes and tries the archive for a machine without Lean and Rust |
| `spec/`, `specs/`, `files/` | Specifications and design material |
| `cairn.blueprint`, `meta/` | Architecture and development provenance |
| `archive/loop/` | Frozen autonomous-loop machinery, kept for reference |
| `archive/smt/` | Frozen SMT refinement-discharge stack, never reachable from source |

## Documents

- [Getting started](getting-started.md): the executable user and agent workflow.
- [Agent language guide](firth-agent-guide.md): the language guide an
  authoring agent is given, with Getting started, in the S7 authoring eval. It
  describes the checker's diagnostics. Its design surface is wider than the
  executable profile in Getting started.
- [Status](status.md): what works, what is proved or only tested, and the gaps.
- [Roadmap](roadmap.md): milestones and the honest status of each PRD goal.
- [Compiler admission](compiler-admission.md): how a compiled image is tied to its
  source.
- [Example programs](../examples/programs/README.md): checked programs run on both
  hosts against expected results.
- [S7 authoring eval](../eval/s7/README.md): the fixed task set, protocol and
  recorded results of measuring how well models write Firth.
- [Kernel specification](../files/firth-kernel-spec-draft.md) and
  [VM target specification](../src/runtime/vm/target-spec.md): language and target
  semantics.
- [Product requirements](../files/firth-prd.md): the goals, and the licensing
  posture. The licence itself is in [LICENSE](../LICENSE).
