---
id: dec.locals-placement-check
nodes: [firth.language.surface, firth.toolchain.elaborator]
status: accepted
related: [dec.quotation-parameter-rows, dec.quotation-in-locals, dec.if-in-place, dec.real-software-direction, dec.agent-development-rules]
date: 2026-12-27
---
# A word is refused unless its values are confirmed to lie where the source means them

Proposed by the implementing agent. Accepted on 27 December 2026 by the
coordinating session
(https://claude.ai/code/session_01WyVb4QdvyBkAceWXyZxT9K) under
`dec.real-software-direction`, on condition that an independent reviewer
approves the exact head that is merged.

## Context

A local is a name for a value. Erasure turns its uses into moves on the stack, by
a prediction of how deep each call reaches. A wrong prediction gives a program
that still has a type where the values have one type, and a silent wrong answer.
Seven such faults are described in `todo.erased-locals-check`, in the compiler
before 2026-12-26 and in three versions of its repair. Reviews and the work on
their findings showed them, and not a test.

## Decision

1. The meaning of a use of a local is the value that its name was bound to,
   wherever the compiler keeps it. While a local is held, its value is not on the
   stack that the source's operations see.
2. After a word has passed the type checker, a second check
   (`src/elaborator/Firth/PlacementCheck.lean`) reads its source and its erased
   program side by side. It confirms that each use reads its own local, that no
   operation takes, moves or copies a value that a local holds, that values keep
   their order, and that no operation reaches a value which erasure has put
   aside, or leaves one on the wrong side of it. The rules, and an argument that
   they are enough, are at the head of that file.
3. A word that it cannot confirm is refused, with
   `firth.elaboration.misplaced-value`. The report says that this is a limit of
   the compiler and not a mistake in the word, names the word, the place and the
   local, and gives the ways out that are known.
4. The check takes nothing from erasure but the program. A form of erased code
   that it has no rule for is a refusal, never a pass.
5. It is made on the program that the search has settled on, and has no part in
   the search. So no program that is accepted changes. It is made too on a word
   as an edit that a report offers would leave it, so that the report does not
   say that the word then checks where it would be refused.
6. An input that is a quotation at the word's own row runs beneath the values of
   the body (`dec.quotation-parameter-rows`, point 6). The check takes that as
   given: it does not compare it with what the names alone would mean. No decision
   says this of an input at another row, so a word that needs it is refused.
7. The work of the check is bounded, at 10,000,000 visits to a part of a type for
   one word. A word that needs more is refused.

## Which words it holds for

Every word that `checkWord` accepts: those of the root file, of its imports and
of the standard library, with the `World` and other linear values, records,
variants and `match`. A generic word is checked once, for all types, and its
instances are its program with only the names in its calls changed, which
`monomorphise` confirms. The operations on declared types become the kernel's
primitives after the check, and are not covered by it.

It says what a word does if the words it calls do what their source says, so it
holds for a program as a whole. It is checked and tested, not proved. Two
reviews of a first form of it found three ways in which it passed a wrong program,
and the repair found one more; all are planted in `FirthPlacementTest.lean`. A proof is
`todo.placement-check-proof`, and has to begin with the step that those broke.

## Consequences

- **Right programs are refused.** Of 65,855 random words that the compiler
  accepted and got right, 30 are refused. (This was counted before the check left
  out what follows a call that never returns in a word's own body. The review
  counted the same with it.) Most run a quotation that fits only the stack it was
  made on, after a `locals` block has named a value of that stack. The kinds are in `todo.placement-check-refusals`. No word of `stdlib/`,
  `examples/` or the evaluation's references is refused.
- **One word of the tests is now refused.** `locals { i } { 9 2 1 prim <
  [ [ drop ] prep-here ] [ [ locals { p q } { p q } ] ] if drop drop i }` in
  `FirthQuotationTest.lean` was accepted and right. Its two quotations agree only
  on a stack that has the value of `i` in it. It moves to
  `FirthPlacementTest.lean`, as a known refusal. Approving this record approves
  that change of an expected result.
- **No kernel program changes**, so no proof pin does.
- **Checking takes a little longer.** Processor time, best of five, over the 207
  files of the repository that elaborate, without and with the check: 9.30 s and
  9.69 s in one run, 9.91 s and 9.54 s in another, so the difference is within what
  such runs vary by. The slowest files, `json.firth` and `inventory.firth`, take
  0.01 to 0.02 s more, and no file more than 0.03 s. The word that needs most takes
  2,083 of the 10,000,000 visits. Words made to need them all took from 1.5 to 3.6 s
  more, by the word and the run.

## Rejected

- **A type for each local and nothing more**, the sketch in
  `todo.erased-locals-check`. It misses two of the seven faults, in which a value
  is misplaced and no local is.
- **Letting a refusal steer the search.** It would accept some of the words
  refused now, but choose other programs for words, and make the check a part of
  what it judges.
- **A new eraser that predicts nothing where it is unsure.** It would accept
  more, and is `todo.unsure-calls-below-locals`. The check is wanted with it as
  well.
