---
node: firth.ecosystem.specs
status: done
created: 2026-12-15
---

## Goal

Real programs written in Firth, run from the command line on real input
(`dec.real-software-direction` section 1 R6, work order line 10). These are
the consumers that decide what the language and its library need.

## Acceptance criteria

- At least five programs in `examples/`, each reading input through the
  world and writing output, each with a short specification and expected
  outputs written from that specification before or apart from the program
  (rule 10), and at least one over 500 lines of Firth:
  1. a word, line and byte counter over standard input or named files;
  2. a JSON parser and printer (parse to a declared tree, print it back,
     report the position of a syntax error);
  3. a CSV aggregator (group by a column, sum and count another, sorted
     output);
  4. an expression calculator with a tokeniser, a recursive-descent parser
     and an evaluator over 64-bit integers, reporting overflow and division
     by zero;
  5. the inventory allocator taking ID strings, with the host's base-65
     encoding removed and the duplicate-ID contract stated on the strings
     and proved in Lean, with its proof record bound to the new word bodies
     (the third item of `todo.language-text-values`; no proved contract is
     dropped, `dec.real-software-direction` section 10). This closes only when
     B1 to B15 of `dec.proofs-over-declared-types` are proved and recorded in
     `src/proofs/records.json`. All fifteen are
     (`src/proofs/Tools/`): B1 to B14 are about `batch.firth`, and B15, that each
     `order` line printed has its own ID with its own quantity and reason, about
     `main` of `inventory.firth`.
- Each runs with `firth run` on the production executor and passes its cases
  under `firth test`, within stated input sizes. The reference and the
  production executor decide, and the other two must agree up to their limits
  (`dec.firth-test-executors`, which changed this from "on all three
  executors").
- The host does only what the specification gives it: starting the program
  and supplying the world. No parsing, formatting or data handling in host
  code (rule 6).
- Every language or library gap met while writing them is reported in the PR
  and filed as a todo.
- CI runs the cases. A planted bug in one program (a wrong separator, an
  off-by-one) fails its cases.

## Evidence

Looked at on 24 December 2026, at b2f23c6. The pull request that sets row R6 of
`docs/roadmap.md` to Met has the runs.

- The programs are `count`, `json`, `csv`, `calc` and `inventory` in
  `examples/tools/`, with 336, 784, 349, 343 and 391 lines of Firth that are neither
  blank nor only a comment.
- The specifications and main cases of `calc`, `csv`, `json` and `inventory` are of
  5d067f6 (in #287), before any of the programs. Those four case files have not changed
  since. Those of `count` are of 284af4a and 2aaa81f, before 3be153a, which adds the
  program.
- CI plants a wrong expected result for each program. A bug planted in a copy of each
  program (`csv`: `;` for a `,`; `calc`, `json` and `count`: off by one; `inventory`:
  `<` for `<=`) fails 27, 37, 62, 3 and 10 of its main cases, in the order `csv`,
  `calc`, `json`, `count`, `inventory`. These are not in CI.
- B1 to B15 are in `src/proofs/records.json` (`todo.inventory-tool-proof` has the
  theorem of each).

What stays open is in the row, each with its todo.

## Traceability

`dec.real-software-direction` section 1 (R6). Needs `todo.firth-command`,
`todo.world-io`, `todo.vm-production-executor`,
`todo.data-declarations-and-match` and `todo.standard-library`. Of the
language todos the word counter needs only `todo.text-values` and
`todo.world-io`, so it comes first.
