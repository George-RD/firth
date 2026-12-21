---
node: firth.toolchain.agent
status: open
created: 2026-12-16
---

# Checking a deeply nested program takes most of a minute, and `firth check` runs out of memory on it

Found in review of `todo.firth-command` (PR #267). Measured on 16 December
2026 on a 4-core container with 15 GB of memory, wall-clock time with `date`:

| Input | `python3 tools/loop/firth_run.py check` | `firth check` |
| --- | --- | --- |
| `nested.firth`: `: main ( -- ) ` then `[ ` 20000 times, `] ` 20000 times, `drop ;` | 50.9 s, then fails: the elaborate adapter's answer is too deep for Python's JSON decoder ("maximum recursion depth exceeded") | killed by the system (exit 137) after 94.4 s, with no output |
| `nested2k.firth`: the same with 2000 | 2.2 s, success | 0.8 s, refused by the compiler (quotation nesting 33 over the target bound of 32) |
| `long.firth`: `: main ( -- n:Int^many ) 0` then ` 1 prim +` 10000 times (30001 body items) | 1.8 s, success | 2.9 s, refused by the compiler (20001 instructions over the target bound of 4096) |

So the elaborator itself takes most of a minute on 20000 levels of nesting,
whichever front end calls it, and neither front end then gives an answer:
the Python runner cannot decode the result, and `firth`, which elaborates
in process and then reads the answer and compiles, exhausts memory. Which
step uses the memory was not measured. A reviewer reported over 100 s for
`firth check` on a 30000-word body; the 30000-item body above takes 2.9 s, so
that input was a different one and is not reproduced here.

The target admits at most 32 levels of quotation nesting and 4096
instructions per body, so such programs are refused in the end; the cost is
in reaching that answer.

To close: checking a program the target bounds refuse ends with that refusal
(or a checker diagnostic) in time linear in its size, for both inputs above,
with a test that runs them under a time and memory limit; or a source-size or
nesting limit refuses them early with its own diagnostic.
