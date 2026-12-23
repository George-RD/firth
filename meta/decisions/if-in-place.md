---
id: dec.if-in-place
nodes: [firth.language.surface, firth.toolchain.elaborator]
status: accepted
related: [dec.locals-input-order, dec.linear-quotation-parameters, dec.kernel-cost-semantics-claims, dec.real-software-direction, dec.agent-development-rules, dec.data-and-match-syntax]
date: 2026-12-22
---
# The branches of a literal `if` are erased in place

Approved by the coordinator under the delegation in
`dec.real-software-direction`.

## Context

A quotation is a value, so one that uses a local is closed over it: erasure
writes a `quote` and a `compose` for each local it uses. Until now that held
for the two branches of `[ a ] [ b ] if` as well. Both branches were built
each time the `if` ran, and one of them was dropped at once. In a compiled
loop about half of all steps did nothing else (`todo.if-closure-cost`).

It also had a cost in what could be written. The kernel's `if` takes `many`
branches, since it drops one, and a branch closed over a linear value is
`linear`. So a local that holds the `World` or a `^linear` quotation could not
be used in a branch at all, though using it once in each is sound.

## Decision

1. In `c [ a ] [ b ] if`, with both quotations written just before the `if`,
   the branches capture nothing. Each is erased against the stack that is left
   once `if` has taken the condition, and finds the locals there. The rule is
   in `spec/surface/syntax.md` section 5. The arms of a `match` are such
   branches, since a `match` is written as `if`s before locals are erased.
2. A linear local is used exactly once on every path: once in each branch, or
   in neither. One that a single branch uses is refused with the new code
   `firth.linearity.branch-usage`, or `firth.linearity.match-arm-usage` for the
   arms of a `match`. `firth.linearity.match-arm-capture` is removed: what it
   refused is either accepted now or one of these.
3. Where neither branch uses a local, and one is used after the `if`, the
   whole `if` runs below the locals when that is cheaper, as before. Each
   operation in a branch would otherwise move them out of its way.
4. A quotation that reaches an `if` in any other way is still a closure.
5. The kernel, `Γ`, the compiler's lowering, the target format and the VM do
   not change.

## Consequences

- **The kernel terms of existing programs change, and so do their steps and
  kernel cost.** What they compute does not. Of the 480 example cases that
  report a kernel cost, 355 cost less and 125 the same.
- **Some programs cost more.** Where a branch does use a local, and does many
  operations on values that lie below other locals, each of those moves the
  locals out of its way; before, the branch ran below them. The extra has no
  fixed limit: it grows with the operations in the branch and with the locals
  above the value. With five locals, a branch of 20 operations takes 261
  steps against 142, and one of 164 operations 1,665 against 538. Of 240 runs of
  random programs made to do this, 67 cost more, the worst by 43 per cent (414
  against 289), which is the worst of that sample and not a bound. In programs
  whose branches use locals often the total fell by 24 per cent. The remedy in
  a source is to name the value the branch works on, which is cheaper than both
  forms: 37 and 181 steps for those two programs.
- **The cheaper form is not chosen when a branch uses a local**, though the
  compiler could compare the two there as well. The other form builds closures
  again, whose allocations the steps do not show, and it cannot hold a linear
  local, since the kernel's `if` takes `many` branches. The case is left open in
  `todo.if-locals-above-values`. Where neither branch uses a local (point 3) 4
  of 540 runs cost more, by at most 2: which way is cheaper is estimated along
  the longest path.
- Proofs that follow a changed body step by step are redone against the new
  export: `abs`, `core.min-int`, `core.max-int`, `gcd` and the inventory
  allocator. No contract is weakened, and the bounds they state are lower: for
  `allocate-batch` with n requests, `89 + 101n + 130n(n-1)/2` in place of
  `165 + 202n + 163n(n-1)/2`, for its kernel cost and its steps. The exports,
  digests and proof records are regenerated.
- **More programs are accepted**: those that use a linear local once in each
  branch, and generic words that do so at `World`. No accepted program is meant
  to be refused, and none is known to be: `firth check` gives the same answer
  as before for every other Firth source in the repository. This is tested, not
  proved.
- **Two `^linear` quotation parameters left in different orders by the two
  branches are refused**, as before: `c [ f g ] [ g f ] if`. Each has a usage
  of its own, which a call chooses, so the two are not of one type and no stack
  fits both. The report says so and asks for one order, though not yet for an
  `if` inside a branch or a quotation (`todo.internal-operation-diagnostics`).
- The compiler theorem covers more runs: a branch that uses a `World` held in
  a local no longer captures it (`todo.compiler-linear-captures`).
- **Nothing proves that erasure keeps a program's meaning**, before or after
  this change. What is proved is that the relation `ErasureRel` describes what
  the eraser did. The evidence for the meaning is tests whose expected results
  do not come from the compiler: `check_locals_erasure.py --branches`, which
  runs the source with its own evaluator, and the example cases.
- The elaborator is trusted for its choice of moves only as far as typing: the
  result is checked against the kernel's typing rules, which cannot tell two
  values of one type apart.

## Alternatives rejected

- **Fuse the steps when the production executor loads a program.** This was the
  easier option: no kernel term, proof or pin would have moved. A prototype
  took about as little time to run. But the reference interpreter's steps and
  the kernel cost stay as they were, so every cost bound proved from now on
  would pay for closures that no longer exist at run time, about 250 lines
  would join the executor with no proof, and linear locals would still be
  refused in branches. The proofs would have to be redone later, when there are
  more of them.
- **A branch instruction in the target.** After this change it would save at
  most 17 per cent of the steps left in `wc`, for a new opcode, image format
  and cases in the compiler's proof.
- **Cheaper closures in the executor**, with a few captures stored inline. The
  steps and the kernel cost stay as they are.
- **The same rule for `[ a ] call` and `[ a ] dip`.** It is the same idea and
  worth having (`todo.literal-call-in-place`). It is left out because it is
  rare in loops and would widen this change.
