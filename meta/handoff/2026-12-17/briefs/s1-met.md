# Brief: move roadmap goal S1 back to Met (AGENTS.md rule 1)

You are the implementing agent for one rule-1 PR in `George-RD/firth`.
Work in your own worktree. Branch `claude/s1-met` from `origin/main`
(which contains #271, "Kernel typing with row instantiation", merged as
2048cd1 on 16 December 2026; cite it as #271 at 2048cd1).

Ownership: this PR owns `docs/roadmap.md` until it merges. Another PR
(the checked 64-bit registry) will edit the S5 row later and waits for
you, so keep your edit to the S1 row only.

## What the PR changes, and nothing else

Rule 1 allows a status PR to change only three things:

1. the S1 status cell in `docs/roadmap.md` "Goal status" (now
   `**Reopened**`), to `Met` if and only if the evidence meets the goal;
2. the gap text in S1's row;
3. the gap todos (`meta/todos/`): close the ones the evidence discharges,
   file any remaining gap as a todo.

Do not touch any other row, any spec, any Lean file or any other file.
If you find that a code or spec change is needed before S1 is met, stop
and report it instead of making it.

## The goal, as written

PRD S1 (`files/firth-prd.md` line 99): "Kernel metatheory (type safety,
determinism) mechanised in Lean with zero admitted lemmas."

The roadmap row (read it whole on `origin/main`) defines done as:
preservation and progress proved for a typing judgement that matches the
specification's typing rules (the (WORD) divergence closed, the (PRIM)
erratum in the specification, and the reading of (QUOTE)'s "fresh row"
settled by decision record, as `todo.kernel-typing-row-instantiation`
sets out), progress matching the specification's statement once its
fault erratum is in, determinism kept, and zero admitted lemmas (no
`sorry`, `admit`, `axiom` or new `native_decide`, rule 11). It covers the
kernel calculus, not the surface elaborator.

## What you must check, each with a tool result from this session

Go through every narrowing the current row lists and say, with a file,
line and theorem name at the merged #271 commit, whether it is closed:

- `AtomTyping.word` types a word only at its declared entry type: closed
  by row substitution? (`word_rule_closed`, `inc_called_deeper`,
  `factAcc_called_deeper`.)
- `StackTyping.empty` types the empty stack only at `.row "ρ"`, and
  #271 left it unchanged. Decide honestly whether this still narrows the
  judgement relative to the specification's stack typing. Read the
  specification's rule for the empty stack. If the specification types
  the empty stack at any row, find (or report the absence of) a theorem
  that makes the two agree for type safety, for example that a program
  typed from any row variable is typed from `ρ` by the substitution
  theorem (`ProgramTyping.subst`). If no theorem covers it, that is a
  remaining gap: S1 stays Reopened or the gap is stated and filed,
  whichever the goal's wording requires. Do not paper over it.
- `AtomTyping.prim` only at exactly its signature: closed by σ?
- `AtomTyping.quote` with a bare row input: now any frame? The decision
  record `meta/decisions/kernel-row-instantiation.md` settles "fresh
  row"?
- The programs the row names: `1 2 3 prim +`, `core.min-int` (and so
  the core dictionary), `fact-acc`, a word under a deeper stack,
  `x quote y quote compose`, `1 5 quote call`. Name the theorem in
  `src/interpreter/FirthTypingTest.lean` that derives each.
- Progress versus the specification's progress statement: is the fault
  erratum in `files/firth-kernel-spec-draft.md` (§4, §5, §6 item 3), and
  does the Lean `progress` statement match it, premises included
  (`PrimitivesTotal`, `LiteralTypingSound`, the dictionary condition)?
- `step_deterministic` unchanged and premise-free.
- Run `python3 tools/loop/check_zero_admit.py` on the merged main and
  quote its last lines (the axiom audit). Run `lake build` first if
  needed (one build at a time).

Also read `todo.kernel-typing-row-instantiation.md` and
`todo.kernel-metatheory.md`, and the rowless-signature criterion that
#271 added to `todo.kernel-checked-elaboration.md`. The rowless gap is
about the elaborator (a source signature with no row has no kernel stack
type yet), not the kernel calculus; say in the row why it does not block
S1 if that is your finding, and point to the todo.

## The row text

Keep the row's style: what is proved, where, with theorem names, then
"Met on <date> under `AGENTS.md` rule 1" and "Evidence: #271 (...)", and
any gaps that remain, each with its todo. Plain British English, no
em-dashes. Keep the history sentence about #270 short.

If the evidence does not meet the goal, do not open a Met PR. Instead
report exactly what blocks it.

## Checks before pushing

- `git diff --stat origin/main` shows only `docs/roadmap.md` and files
  under `meta/todos/`.
- `git diff --check` clean.
- `for t in tools/loop/test_*.py; do python3 "$t"; done` if any of them
  read the roadmap or todos.

## PR

Open the PR with `gh api` (REST only). Title: "Roadmap: S1 met (kernel
typing with row instantiation, #271)". The body names each check above
with its evidence, lists each gap with its todo, and says what was not
run. Commit trailer and PR footer as in the session's attribution rules.
Do not merge. Report the PR number, head SHA, and your evidence table.
