---
id: dec.quotation-copies
nodes: [firth.language.surface, firth.toolchain.elaborator]
status: proposed
related: [dec.quotation-in-locals, dec.type-system-specification, dec.quotation-parameter-rows, dec.real-software-direction, dec.agent-development-rules]
date: 2026-12-25
---
# A quotation written in a word is written again where one use needs a type of its own

Proposed. It is accepted only by the coordinating session, after independent review.

## Context

A quotation in a local is one value and has one type, so all its uses share one stack
below what it takes and one type for each value. `dec.quotation-in-locals` parks a
local, so that uses above different values run on one stack. That does not help where
two uses need two types whatever is moved: a quotation used and also returned, returned
twice, one whose own results are run on two stacks, one used at `Int` and at `Text`
(`todo.returned-quotation-reuse`). Writing the quotation again by hand is accepted.

## Decision

1. A word is erased, checked and searched as before. Only where that ends in a refusal,
   and not at the limit, are copies tried, from the choice of parked locals that the
   search ended with. So a word accepted before keeps its kernel program and its cost.
2. A **copy** stands in place of one use of a local: the text of the quotation that the
   local holds, erased and checked there like any other. Tried in turn, and kept when
   the check gets further: one use, the nearest before the error first; all uses of its
   local but the first; all of them; the same for every such local; one more local
   parked. So a quotation that a word returned is still parked. The full order is in
   `spec/surface/syntax.md` section 5.
3. Only a quotation written in the same word is copied, where every local that it uses
   is still in scope at the use. A linear value in it is then used twice, which is
   refused as when written by hand. Names are told apart by the block that binds them,
   so a block between that binds the same name changes nothing.
4. The copies of one word may add at most 1,000 operations, counted as written: each
   number, word, primitive, use of a local and quotation, with what is in it. A word that
   needs more is refused with `firth.type.quotation-copies`, which names the local, the
   use, the count and the way out: a word with that body, and `[ name ]`. An operation
   takes about 6 bytes in an image, so this is about 6 KB, of the 1 MiB that an image
   may have. The number is there because copies of copies can double at every level: the
   text of eight nested blocks adds 6,078 operations. It is a quarter of what one body
   may hold (4,096). Where a word needs more than 20,000 it is not checked that they
   help, and it has the report of `dec.quotation-in-locals`.
5. The checks for copies take from the limit of the search (`dec.quotation-in-locals`
   point 5), as they are, with what the copies add. Where it is reached the report is
   as there: the checker's first, which says that the word may be right.
6. Parking nests a call once more for each value in the way, and a compiled word may nest
   32 deep. Where the word found is too deep or has a body too long to compile, a copy
   at every use is tried with nothing parked. With the first use of each local left as it
   is, the types of 24 held quotations nest until the check of the kernel's rules gives up. If that is no
   better the word is refused by the check, with `firth.type.quotation-copies` at a use,
   and not by the compiler, whose report names no place. A word that is too large with
   no copy keeps the compiler's report.
7. A mistake that is left once copies are made is reported, as with parking. No choice is
   taken whose error lies in text that is copied: it could be one that only the copy has,
   and the report would point at the quotation, and not at the use. Then the report is
   the one before. Every place in a report is that of the source, names are those of the
   source, and the warnings are those of the word without copies, so none is given twice.
8. A report of a value of the wrong type ends the search for locals to park, but not
   this one: `[ Option.none ]` can leave an `Option Int` at one use and an `Option Text`
   at the other. As such a report is mostly of another mistake, a copy at every use but the
   first of each local is tried first, and nothing else if that gets no further.
9. Local quotations are still not generalised (`spec/types/type-system.md` section 2.2).
   Each copy is a quotation of its own with one type, and the checker sees only the
   word with the copies written out. The kernel, `Γ` and the typing rules do not change.
   `erase_sound_under` holds of that word. That it means the same as the word written
   is argued and tested, not proved: a quotation is a value that nothing changes, and
   building one has no effect but its steps.

## Alternatives rejected

- **Copy instead of parking**, or before it, the easier one: no
  search for what to park. A copy that captures locals can cost more steps than parking
  (80 against 70 for one that captures four), so words accepted today would get dearer.
- **Generalise local quotations.** The kernel's rules give a value one type.
- **Only a report with the edit.** It leaves the criteria open.
- **Leave a word that is too large to the compiler.** Its report names the word and the
  bound, and neither the local nor the copy that the author did not write.
- **Put the body of a called word in place** as well, for a quotation that it returned.
  It needs names for what the body captures, and is left to
  `todo.uncopied-quotation-uses`, with two other cases that have no text to copy.

## Consequences

- `used-then-returned`, `returned-twice`, `left-twice` and `two-types` of
  `todo.returned-quotation-reuse` are accepted with the results stated there. Their
  programs move from the refused examples to
  `examples/programs/copied-quotation.firth`. This is the change that the criteria of
  that todo ask for, and no expected result of an accepted program changes.
- A quotation that never returns, such as `[ drop loop ]`, is accepted at two uses when
  it is written in the word. `ElaboratorDiagnosticsTest` expected a refusal, and keeps
  that report with one that an `if` chose.
- A refusal takes longer, as the choices of copies are checked too. Processor time
  of `firth check` before and after, on a shared machine, for words that hold 48 and 56
  quotations, each used twice, and return one: 1.0 to 2.4 s and 1.7 to 3.8 s, 5.8 to 9.4
  and 7.4 to 16.5 s, 2.7 to 6.5 and 4.2 to 6.7 s, 4.4 to 9.9 and 8.2 to 14.9 s. They were
  refused, and are now accepted and compiled. The slowest measured holds
  28 quotations used inside some 30 nested ones: 27.7 s, and now accepted in 48.4 s
  (`todo.nested-quotation-checking-time`). Words that reached the limit before still do,
  in 5 to 12 s where it was 4 to 13 s.
- A word whose search ended below the limit can reach it with copies. Its report
  was then of two uses, and now says that the word may be right.
