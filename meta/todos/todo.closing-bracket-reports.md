---
node: firth.toolchain.elaborator
status: done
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

## Resolution

The parser goes on with the next declaration (`parseEach`,
`src/elaborator/Firth/Parser.lean`). A word that did not parse keeps its
declared stack effect, so its callers are checked. Where a type, an import, a
`use`, a vocabulary's head or a word's name could not be read, and after a text
that is not a token, only syntax errors are reported.

`src/elaborator/Firth/Brackets.lean` tries every single change of the closing
brackets (up to three of a kind missing or too many, one in place of another,
two in the wrong order), and weighs what is left against the shape of `if`,
`match` and `locals` and the indentation. The hint gives a change only when one
stands out, calls it likely, and says whether the word is accepted with it.
Two mistakes in one word get no suggestion, only the list of what is open.

The planted cases are in `runBracketTests`
(`src/agent/Firth/Agent/ElaboratorDiagnosticsTest.lean`), and `runRecoveryTests`
and `runRepairTests` (`src/elaborator/FirthParserTest.lean`).
