---
id: dec.linear-quotation-parameters
nodes: [firth.language.types, firth.toolchain.elaborator]
status: accepted
related: [dec.quotation-parameter-rows, dec.real-software-direction, dec.type-system-specification, dec.agent-development-rules]
date: 2026-12-21
---
# What `^linear` means on a quotation parameter

Approved by the coordinator under the delegation in
`dec.real-software-direction`. It restates the linearity criterion of
`todo.quotation-typed-parameters`.

## Context

The kernel has two usages. A quotation that captured a linear value, such as
the world, is `linear`; any other is `many`. A `many` value may be copied and
dropped, a `linear` one neither. There is no conversion between them.

The todo asks that a `linear` quotation parameter be used "at most once". The
kernel has no way to drop a linear value, so a body that never uses one does
not type-check: the only reading it can enforce is once on every path.

A word like `with-file`, which runs its quotation once, should take both a
quotation that captured the world and one that captured nothing.

## Decision

1. A `^linear` quotation parameter is used **exactly once on every path**:
   by `call`, `dip` or `compose`, or by passing it to a word. "At most once"
   in the todo is restated so.
2. It is **usage-generic**. Its usage is a parameter of the word, chosen at
   each call to be `many` or `linear`, and each choice becomes an instance of
   the word, as a type argument does (`todo.generic-words`). A word with n
   such parameters has at most 2^n usage instances for each choice of types,
   and they count toward the instance cap.
3. The instances are built by the pass of `dec.generic-words`, so a
   `^linear` quotation parameter takes both. (Until that pass was built it
   took only a quotation that captured a linear value, and another was refused
   with `firth.linearity.callback-not-linear`. That code is gone.)
4. The rules that already hold for linear values enforce the first point, and
   their reports name the parameter: `firth.linearity.copy` and
   `firth.linearity.unconsumed-resource` for one used as a local or copied or
   dropped on the stack, and `firth.linearity.usage-mismatch`,
   `firth.type.branch-mismatch` and `firth.type.declared-effect-mismatch` for
   a path that leaves it.
5. The kernel's two usages do not change.

## Consequences

- An `if` takes `many` branches, so a branch cannot capture a `^linear`
  parameter as a local. It stays on the stack under the condition, and both
  branches use it. (`dec.if-in-place` amends this: a branch written at its
  `if` captures nothing, so it may use such a local, once in each branch. Two of them have to be left in the
  same order by both branches: each has a usage of its own, so they are not of
  one type.)
- An output declared `^linear` is `linear` at every call, so a word cannot
  return a `^linear` parameter (`todo.linear-quotation-outputs`).
- Every linear argument is, for now, a quotation that captured a linear value,
  such as the world. The
  compiler's proof (`compileWords_correct`) does not cover a program that
  captures a linear value until `todo.compiler-linear-captures`, so a linear
  instance runs only outside that theorem.
- The two instances of a word have one source body, and so one body digest. A
  proof record has to name the instance it covers.

## Alternatives rejected

- **Refuse to capture the world** until generic words exist. It would need no
  rule about `^linear` parameters now. The cost is that every word that takes
  a quotation and runs it once, which is most of what programs that read and
  write need, would be written twice or rewritten later: once threading the
  world through the quotation's own effect, and again when capture arrives.
- **A third usage, "at most once"**, with a kernel atom to drop such a value.
  It changes the frozen kernel for a case that a `many` parameter covers.
