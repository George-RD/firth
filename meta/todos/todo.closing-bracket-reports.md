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

Only the naming of the open bracket is done (#394). The first criterion is met in
part, the second is not met, and the third is met in part.

**First: in part.** When a closing bracket does not fit, or a word ends with a
bracket open, the message names the innermost open bracket, if there is one, with
its line and column, and the hint lists the open ones, the innermost six at most
(`src/elaborator/Firth/Brackets.lean`, and `bracketParams` in
`src/agent/Firth/Agent/ElaboratorDiagnostics.lean`). Where a `;` is too early and
the brackets after it close everything, the hint is to delete or move that `;`, as
before. Missing:

- what is missing or too many: no change is suggested;
- an unclosed bracket that the parser reports as something else, as in
  `: f ( -- r:Int) { 1 2 3 prim seq.len ;` (the `{` of a sequence) and
  `: f (n:Int -- r:Int) locals { n { n } ;` (the list of names), or at the end of a
  `match` arm (`todo.match-arm-brackets`).

Pull request #394 first had a search for the change that was meant, and its commit
`cefec14` still has it. It tried each single change of a closing bracket, checked the
types of the word with it, and called a change likely when it fitted. There is
reason to try again: of the 24 refusals for brackets in the run of 1 January (#398),
which the search had not seen, 19 got a change, and each was the word that the
author wrote next (the figure of two reviewers). It was taken out for its cost. A
file that `main` refuses in 0.04 s took up to two minutes, because erasure tries a
nested quotation again for each number of values below it. Six reviews each found a
slow file, not all for that reason, and limits on the size of the file did not
bound the time. The next attempt needs:

- a counter of steps inside erasure, which counts the retries of quotations too;
- a stop that is an error the retries do not catch (`quotationAttemptsWithProof`
  catches every underflow);
- one budget for all the bodies that are tried, which each of them is charged to;
- these cases, planted: 40 nested `[ ... ] dip` in a word that pushes 41 numbers
  and has one `]` too few (721 bytes, 29 s); 20 nested `dip`, each followed by an
  `if` (1.2 KB, 9 s); 100 nested quotations, each with ten `drop` (5.9 KB, 117 s);
  a second word with 24,500 local names (12 s); and an import that holds a number
  of 190,000 digits (4.5 s).

**Second: not met.** The checker stops at the first syntax error, as it always
did. Going on with the next word was tried four times in #394, each time from
fewer places, and was dropped. The last version went on only after a body whose
first `;` was followed at once by the next declaration, the `}` of the vocabulary
or the end of the file. Each review still found files in which one mistake gave a
second, false report, because text after a mistake in brackets can look like the
end of a word when it is not:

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

**Third: in part.** Cases of each kind are planted in `runBracketTests` with
reports written by hand, most of them with a type error in another word. That error
is not reported, since the second criterion is not met.
