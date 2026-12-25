---
node: firth.toolchain.compiler
status: open
created: 2026-12-24
---

# `firth test` is slow on a program that calls deeply nested quotations

A program that builds quotations nested `n` deep and then calls the outermost one, which
calls the next, takes `firth test` time that grows with the square of `n`. One that
drops them does not. At d88b804, on the development container:

| Depth | Calls them | Drops them |
| --- | --- | --- |
| 10,000 | 3.6 s | 0.2 s |
| 20,000 | 22 s | 0.4 s |
| 40,000 | 104 s | 0.7 s |

Neither VM executor is slow: at 20,000 deep the two took 0.2 s together. The time is in
the Lean target semantics. `enter` (`src/compiler/Firth/TargetSemantics.lean`) asks at
each call whether the quotation holds a linear value, and `linearValues` walks all that is
nested in it. At 100,000 deep the target semantics reaches its 1,000,000 steps before the
calls begin, and the case takes 1.5 s.

```firth
: nest (forall ρ; ρ q:[ ρ -- ρ ] n:Int -- ρ q:[ ρ -- ρ ])
  locals { q n } { n 0 prim = [ q ] [ [ q call ] n 1 prim - nest ] if };
: all (forall ρ; ρ n:Int -- ρ r:Int) locals { n } { [ ] n nest call 1 };
: main (w:World^linear -- w:World^linear) 20000 all drop;
```

## Acceptance criteria

- A case that calls quotations nested 20,000 deep is judged in under 2 seconds, by all the
  executors that judge it today, and `compileWords_correct` still holds of the target
  semantics.
- A test fails on the code as it is now.

## Traceability

Found while finishing rows R2 and R5 of `docs/roadmap.md`. `claude/deep-quotations` took
two other squares out (`todo.vm-production-executor`).
