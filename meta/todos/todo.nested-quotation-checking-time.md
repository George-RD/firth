---
node: firth.toolchain.elaborator
status: open
created: 2026-12-22
---

## Goal

Erasing deeply nested quotations takes time that grows quickly with the
nesting. A quotation body is tried with no values below it, then with one
more each time it runs out, and each try erases the quotations inside it
again, so the time is multiplied at each level of nesting.

This writes a word with `n` levels:

```python
n = 10
body = "prim + prim +"
for _ in range(n):
    body = f"[ {body} ] call"
print(f": nested (forall ρ; ρ a:Int b:Int c:Int -- ρ r:Int) {body} ;")
```

User time of `firthElaborate` on it, on a 4-core cloud container on
2026-12-22, in seconds. "Before" is #277, where a word could not yet run a
quotation it takes with values in the way, and "after" is #279, which added
that:

| Levels | Before | After |
| --- | --- | --- |
| 7 | 0.09 | 0.17 |
| 8 | 0.25 | 0.55 |
| 9 | 1.38 | 2.25 |
| 10 | 4.98 | 8.92 |

## Acceptance criteria

- The program above with 20 levels takes at most four times as long as with
  10, and with 10 it takes under 0.5 s where the table's 7 levels take 0.17 s.
- The number of values a body takes is found without erasing the quotations
  inside it again for each try.
- The programs accepted and the code given for them do not change, shown by
  comparing `firthElaborate` before and after on the repository's programs
  and on `check_locals_erasure.py --callbacks`.
