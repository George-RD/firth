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

## Progress

The first and third criteria are met, and the second in part.

The parser goes on after an error in the body of a word only when it is certain
where the word ends (`wordEnd`, `src/elaborator/Firth/Parser.lean`): one `;`
stands after its stack effect, and straight after that `;` the next declaration,
the `}` of the vocabulary or the end of the file. The word keeps its declared
stack effect, so its callers are checked. This holds for each further word. At
any other error the parser stops, and no word is checked. Three earlier versions
of this change went on from less certain places too, and a review of each found
false reports of other words.

**Still open:** the other words are not checked when the word with the wrong
bracket has no `;`, has a second one or text after it (as a `;` too early has),
or when the vocabularies of the file then do not close. Going on there needs a
sign of where a word ends that a mistake in brackets cannot blur.

"No error that only the first one caused" was tested with the programs of three
reviews, whose expected reports are written by hand, and by edits at random in
two words of a program: each report but the first was compared with what the
checker says of the same program with the other broken word as it was
(the figures are in the pull request that added this).

`src/elaborator/Firth/Brackets.lean` finds every single change of a closing
bracket (`}`, `]` or `] if` missing, too many, in place of another or swapped
with the next) after which all of them close, and the word is type-checked with
each. The hint calls one likely when the word type-checks with it alone. Of
several, the indentation of a word that has any may choose one, and the hint
says that others fit too; else it says that more than one fits and gives none.
When none fits, or the work limit (`bracketLimit`) does not allow all of them to
be tried, it only names what is open and where the missing one belongs.

Changes that differ only in where a `locals` body ends, with the same meaning,
count as one. Where a local hides a word or an outer local they do not.

Not covered: two mistakes in one word, and a bracket mistake beside a type error
of the same word, usually get no suggestion. When a single change happens to make
the word type-check, the hint gives that one, which may not be what was meant. A `] if` is tried only after two quotations.
A miscounted bracket of a stack effect, a list of names, a type, a sequence or a
vocabulary has the report of that place. `todo.match-arm-brackets` is about the
bracket that ends an arm.

The planted cases are in `runBracketTests`
(`src/agent/Firth/Agent/ElaboratorDiagnosticsTest.lean`), and `runRecoveryTests`,
`runRepairTests` and `runLongFileTest` (`src/elaborator/FirthParserTest.lean`).
