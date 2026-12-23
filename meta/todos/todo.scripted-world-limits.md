---
node: firth.runtime.vm
status: open
created: 2026-12-22
---

# What `firth test` still cannot judge on a scripted world

## Goal

A `firth test` case can give a program an input of the size real programs meet,
and is judged however deep the program recurses. What limits a case is stated in
`dec.firth-test-limits`.

## Done

`firth test` judges a case by the reference and the production executor
(`dec.firth-test-executors`), so the 256 frames and the 1,000,000 steps of the
conformance executor and the target semantics no longer make a case a `DIFF` or
inconclusive, and an answer holds the stack at each step only with `--trace`.
Tested in `src/agent/FirthCliTest.lean` (`executors`) and in
`examples/tools/calc/deep.cases.json`.

The frames, the stack values, the time, the request and the answer have no fixed
limit there any more: the fuel and the memory of the machine set them. A case can
give a text as `{"file": "<path>"}`. Tested in `largerWorlds` of the same file,
each with a wrong byte or a wrong result planted: 1,100,000 lines (2.2 MB)
reversed by plain recursion, 1,100,000 levels of `deep`, and a copy of 1.5 MiB of
text and of bytes that are not UTF-8, also on a VM that changes the last byte.
A program is limited by the 1 MiB of its image alone: the test has one of 1,150
words, whose request is larger, and one with an image of 1,047,569 bytes was judged
by hand in 37 s. Worlds were measured by hand up to 16 MiB of text and 8 MiB of random bytes
(`docs/getting-started.md`).

## Acceptance criteria

- A program that needs much more memory than its world's is refused with a
  message when the reference runs out of it. Today the reference runs in
  `firth`'s own process, which the system then kills.
- A world of 16 MiB that is not UTF-8 is judged in at most 4 GB. The executors
  exchange such bytes as JSON numbers, about 200 bytes of memory for each.
- The available memory is known on macOS too, or the decision accepts that it is
  not.
