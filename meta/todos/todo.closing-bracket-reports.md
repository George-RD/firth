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

## Progress

Hints only. The first criterion is met in part, the second is not met, and the
third is met in part.

**First: in part.** When a closing bracket does not fit, or a word ends with a
bracket open, the message names the innermost open bracket, if there is one, with
its line and column. The hint calls a single change of a closing bracket likely
(`}`, `]` or `] if` missing, too many, in place of another or swapped with the
next) when the word type-checks with it, and a `;` at its end if it has none
(`src/elaborator/Firth/Brackets.lean`, and `withBrackets` in
`src/elaborator/Firth/Pipeline.lean`). Of several, the indentation of the lines
may choose one, and the hint says that others type-check too; else it says that
more than one fits and gives none. A hint without a change lists the brackets that
are open, if any are. Where a `;` is too early and the brackets after
it close everything, the hint to delete or move that `;` stays. Not covered:

- an unclosed bracket that the parser reports as something else, as in
  `: f ( -- r:Int) { 1 2 3 prim seq.len ;` (the `{` of a sequence) and
  `: f (n:Int -- r:Int) locals { n { n } ;` (the list of names), or at the end of a
  `match` arm (`todo.match-arm-brackets`);
- an opening bracket that is missing or too many: no change of one is tried, so a
  change of a closing one may be called likely that is not what was meant;
- two mistakes in one word, or one beside a type error of the same word, which
  usually get no suggestion;
- a word or program over the sizes of `Brackets.Size.most`, or whose changes are
  too much work (`Brackets.limit`), and a file whose imports or other declarations
  cannot be read (the bodies of other words aside), or name something unknown.

**Second: not met.** The checker stops at the first syntax error, as it always
did. Going on with the next word was tried four times in the pull request that
added the hints (#394), each time from fewer places, and was dropped. The last
version went on only after a body whose first `;` was followed at once by the
next declaration, the `}` of the vocabulary or the end of the file. Each review
still found files in which one mistake gave a second, false report, because text
after a mistake in brackets can look like the end of a word when it is not:

- `{ x 1 prim + ; } ;` in a word of a vocabulary: the
  `}` of the `locals` body is taken for the vocabulary's, and the second `;` is
  reported;
- `2 } ;`: the vocabulary closes early, and a later `export` or `vocab` is
  reported as misplaced, or its words as undefined;
- `{ ; record Item.quantity }`: a local named like a keyword is read as a
  declaration;
- a string without its first quote, or a comment of another language, with a `;`
  in it.

These programs are the list `single` in `runBracketTests`
(`src/agent/Firth/Agent/ElaboratorDiagnosticsTest.lean`), which holds that each
has one report. Whoever tries again needs a sign of where a word ends that such a
mistake cannot blur, and can begin with that list.

**Third: in part.** The cases are planted in `runBracketTests` with reports
written by hand, each with a type error in another word. That error is not
reported, since the second criterion is not met.
