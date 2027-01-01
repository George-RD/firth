---
node: firth.toolchain.elaborator
status: open
created: 2026-12-31
---

## Goal

A wrong count of closing brackets costs an author as little as it can, and does
not hide the other errors of the program.

In the trial of whole programs (`eval/s7/programs/results-2026-12-31.md`,
section 4 and appendix A) 34 answers were refused. 20 of these were a wrong count
or order of `}`, `]` or `] if` at the end of a word, where the meaning was clear:
15 with `firth.syntax.invalid-item` and 5 with
`firth.syntax.definition-ended-early`. Of the 16 authors whose first answer was
refused for this, 7 passed in the end. One of them put a `}` where a `] if` was
missing, and one added two brackets where one was missing.

The checker stops at the first syntax error. In 6 of the 20 a real type error lay
behind it, which the report did not name, so an author's only second try can
go on the bracket.

The run with the diagnostics loop of 1 January 2027 (`eval/s7/loop/results-2027-01-01.md`)
met the same, on `b5a8759`. 24 of its 55 refused runs were a wrong count of brackets, by 16 of
60 authors: 19 with `firth.syntax.invalid-item` and 5 with
`firth.syntax.definition-ended-early`. After 12 of the 24 the next run was refused too, for
another bracket or for an error that had been hidden. `mvp-010` had four such refusals
in a row, each in another word. All 16 authors got past it, since they could run again.

## Acceptance criteria

- The report for a word whose brackets do not close names the bracket that is
  open, with its line, and what is missing or too many: `}`, `]`, or `] if` for a
  condition that has both branches. Where more than one repair fits, it says so
  and does not guess.
- After such an error the checker goes on with the next word, and reports the
  errors of the other words too. It gives no error that only the first one caused.
- Planted cases: one bracket too few, one too many, a missing `] if` in a chain, a
  `}` before a `] if`, and each of them with a type error in another word. The
  expected reports are written by hand.

## Traceability

`todo.condition-chains` asks for a form without the chain of brackets, and would
take away part of the cause. `todo.paren-in-body-diagnostic` has the hints that
`definition-ended-early` gives now. `todo.lexical-error-hides-earlier-parse-error`
and `todo.line-only-report-places` are about the order and the place of reports.
