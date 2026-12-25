---
node: firth.toolchain.agent
status: open
created: 2026-12-22
---

# A case cannot expect a trap while a quotation is on the stack

`firth test` compares the whole stack at a trap, and has no way to compare a
quotation. So a case that expects the trap of a word which holds a quotation at
that moment is a tool failure, not a pass or a fail. In `stdlib/text.firth`, a
negative place is a fault in `text.byte-from`, as its comment says, and this case
for it cannot be run:

```text
{"entry": "text.byte-from", "stack": ["ab", 98, -1], "expect_trap": "primitive-fault"}
tool failure: a final stack holds a quotation; body/capture equivalence is not implemented
```

`firth run` shows the trap. The word at fault here holds the quotation itself:
`text.place-where` keeps `wanted` below the place that `prim text.at` refuses. A fault
inside the quotation that a loop runs is judged, where the loop does not hold it on the
stack then: so it is for `seq.each`, `seq.map`, `seq.fold`, `seq.filter`, `seq.any?`,
`seq.sort` and `text.place-where`, and for a loop over the lines of a `World`
(24 December 2026, b82df89).

## Acceptance criteria

- A case with `expect_trap` compares the trap, and the part of the stack that
  can be compared; where a quotation is, it asks that each executor has one.
- The case above is in `stdlib/text.cases.json` and passes.
- An executor that leaves another value where the quotation is still fails.
