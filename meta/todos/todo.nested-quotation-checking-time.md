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

The search for the stacks of quotations held in locals (`dec.quotation-in-locals`,
point 5) erases the word again before each of its checks, and its limit does not
count that. So this time is multiplied by the number of checks, and a refusal takes
long though the search is far from its limit. This word holds 28 quotations, uses
each twice inside 30 more levels, and returns the first. `firth check` refuses it
after 20 to 30 s, with 79 MB, on the same kind of container on 2026-12-25:

```python
names = [f"q{i}" for i in range(28)]
use = lambda q: "x " + "[ " * 31 + f"{q} call" + " ] call" * 31
uses = " ".join(f"{use(q)} {use(q)} prim + prim +" for q in names)
print(": w (forall ρ; ρ x:Int -- ρ r:Int h:[ x:Int -- y:Int ]) " + "[ 1 prim + ] " * 28
      + f"locals {{ x {' '.join(names)} }} {{ 0 {uses} q0 }} ;")
```

Erasing a long body that uses locals many times takes time that grows about with
the square of its length, as each use looks for the later uses of its local. `x drop`
written 1,000 times before such a word (28 held, without the 30 levels) makes the
refusal take 4 to 5 s, and 2,000 times about 12 s, both inside the limit. With
`1 drop` 2,000 times it is under 2 s.

A quotation that takes many values is slow without deep nesting, as it is erased again
for each number of values tried. This word is refused after 39 to 43 s, with 946,111 of
the 20,000,000 that the search may use:

```python
values = " ".join(f"o{i}:Int" for i in range(1000))
names = [f"q{i}" for i in range(8)]
uses = " ".join(f"x [ {q} call ] call x [ {q} call ] call prim + prim +" for q in names)
print(f": big (forall ρ; ρ -- ρ {values}) " + "1 " * 1000 + ";")
print(f": eat (forall ρ; ρ {values} -- ρ) " + "drop " * 1000 + ";")
print(": w (forall ρ; ρ x:Int -- ρ r:Int h:[ x:Int -- y:Int ]) " + "[ 1 prim + ] " * 8
      + f"locals {{ x {' '.join(names)} }} {{ " + "[ [ big ] call [ eat ] call ] drop " * 5
      + f"0 {uses} q0 }} ;")
```

## Acceptance criteria

- The program above with 20 levels takes at most four times as long as with
  10, and with 10 it takes under 0.5 s where the table's 7 levels take 0.17 s.
- The word with 28 held quotations above gets the same report in under 5 s.
- The word above in which `eat` takes 1,000 values gets the same report in under 5 s.
- 2,000 times `x drop` takes at most twice as long to refuse as 2,000 times `1 drop`.
- The number of values a body takes is found without erasing the quotations
  inside it again for each try.
- The programs accepted and the code given for them do not change, shown by
  comparing `firthElaborate` before and after on the repository's programs
  and on `check_locals_erasure.py --callbacks`.
