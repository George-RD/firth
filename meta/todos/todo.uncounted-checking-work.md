---
node: firth.toolchain.elaborator
status: open
created: 2026-12-25
---

## Goal

The limits on the search for the stacks of held quotations and on finding the wrong
arm of a `match` (`dec.quotation-in-locals`, point 5) count all the checking that
takes long. Two parts of it are known not to be counted. Both are older than the
limits. Times are processor time of `firth check` on a 4-core cloud container on
2026-12-25.

**Values that erasure does not see.** The work of a check is taken from the stacks that
erasure saw. It does not know the effect of `[ call ]` below, which runs what it finds on
the stack, so the values left are not counted, though the checker works on all of them:

```python
import sys
run = sys.argv[1]
names = [f"q{i}" for i in range(28)]
uses = " ".join(f"x [ {q} call ] call x [ {q} call ] call prim + prim +" for q in names)
print(": ap (forall ρ ρ2; ρ g:[ ρ -- ρ2 ] -- ρ2) call ;")
print(": big (forall ρ; ρ -- ρ " + " ".join(f"o{i}:Int" for i in range(1000)) + ") " + "1 " * 1000 + ";")
print(": w (forall ρ; ρ x:Int -- ρ r:Int h:[ x:Int -- y:Int ]) " + "[ 1 prim + ] " * 28
      + f"locals {{ x {' '.join(names)} }} {{ [ [ big ] {run} " + "1 drop " * 24000
      + f"] drop 0 {uses} q0 }} ;")
```

With `"[ call ] call"` as its argument this writes a word that is refused after 91 s
(2026-12-26). With `call` the search stops at its limit after about 4 s. So it does with
`ap` since 2026-12-26: before, erasure did not know what a word leaves whose output row is
not its input row, and the refusal took 99 to 105 s, with 6,626,547 of the 20,000,000 used.

**The first check of each arm and of each comparison.** To find which arm of a `match`
is wrong, each arm is checked in its place and the arms are compared in pairs. The first
check of each is not counted. Where the arms are all unlike there is a comparison for
each pair:

```python
import sys
k, n = int(sys.argv[1]), int(sys.argv[2])
print("variant Shape { " + " ".join(f"c{i}" for i in range(k)) + " }")
arms = " ".join(f"c{i} [ {'1 ' * (i + 1)}]" for i in range(k))
print(": w (v:Shape -- r:Int) " + "1 drop " * n + f"Shape match {{ {arms} }} ;")
```

With 60 arms and 2,000 times `1 drop` the refusal takes 58 to 64 s, with 30 arms 14 s,
and with 60 arms and 1,000 times 10 to 15 s. No quotation is held.

## Acceptance criteria

- The words with `[ call ] call` and with `ap` are answered in at most twice the time of
  the one with `call`, either because those values count or because the check no longer
  takes that long.
- The `match` with 60 arms and 2,000 times `1 drop` is refused in under 5 s, and the
  report still says that the arms do not agree.
- Each of the two has a test on the work counted, or on the number of checks, that
  fails on today's code.
- No program in `examples/` or the evaluation's references is newly refused.
- Section 5 of `spec/surface/syntax.md` and point 5 of the decision say what is counted.
