---
node: firth.toolchain.elaborator
status: open
created: 2026-10-11
---

# Report a parse error that comes before a lexical error

The lexer runs over the whole file before the parser, so a lexical error
anywhere is reported ahead of a parse error earlier in the file.

```
: f ( -- Bool ) @ ;
```

is refused with `firth.syntax.invalid-token` at `@` (line 1, column 17),
not with `firth.syntax.unnamed-stack-item` at `Bool` (column 10). Main gives
the same report (`firthElaborate` built at ff6e72a; main at 60b3ad4 changes
nothing under `src/` since), and so does #250 at 3ab6015. #250 orders a name with `_` against parse
errors, but on this path a `_` name before the lexical error is reported in
its place, so `: f ( -- Bool ) a_b @ ;` reports `a_b` and still hides `Bool`
(CodeRabbit on #250).

Parsing the tokens read before the lexical error and comparing positions is
not enough by itself: the stack-effect sub-parser looks ahead for its `)`, so
a truncated token stream may produce a spurious error of its own (not checked).

## Acceptance criteria

- The first error in source order is reported, whether it is lexical or a
  parse error, checked on the program above and on the `a_b` variant.
- A truncated stack effect before the lexical error does not produce a
  report of its own (planted case).

## Progress

Partly done. `parse` parses the tokens read before the lexical error and
reports the earliest of the underscore report, the lexical error and the
parse error (ties in that order). A report from that cut parse must be
decided by tokens strictly before the cut; an end-of-input report from it
is the cut, not an error. For a stack effect that the cut leaves without its
`)`, the prefix is validated and only these are kept: multiple-separators
(two `--` seen), unnamed-stack-item (only when a later token before the cut
shows the item is not `name:Type`), and the row and `forall` binder errors.
Sources with no lexical error are unchanged. The cases are in
`runFirstErrorTests` in `src/elaborator/FirthParserTest.lean`, for instance
`: f ( -- Bool x:Int @ ) ;`, `: f ( -- x:Int -- @ ) ;`, the truncated
stack effect, bracket and refinement cases, and the planted
`: f ( x:Int @ -- ) ;`.

Remaining, so the first criterion is not met yet. Errors whose span starts
before the cut but that depend on tokens after it are not seen, and a later
kept error or the lexical error is reported instead: a second `--` past the
cut (`: f ( -- Bool x:Int @ -- ) ;`), `missing-separator` when no `--`
follows (`: f ( x:Int @ ) ;`) and `mixed-sequence` (`: f ( -- ) { 1 true @ } ;`).
Every error code outside the kept list is dropped on a cut, so the lexical
error is reported instead. The definite ones among them: `invalid-usage`
(`x:Int^banana @`), `invalid-stack-name`, `empty-refinement`, the comma error
of a closed refinement, `expected-name` (`: f ( 5 @ -- ) ;`, `: f ( , @ ) ;`),
`unexpected-token` after a bare name with no `:` (`: f ( x y @ -- ) ;`,
`: f ( Foo y:Bool @ ) ;`), `invalid-name` of a type (`: f ( x:foo.bar. @ -- ) ;`,
`: f ( x:dup @ ) ;`), `invalid-refinement` for a nested `{`
(`: f ( x:Int{ a { @ -- ) ;`) and `multiple-refinements`
(`: f ( x:Int{a}{b} @ -- ) ;`). A `_` name between such an error and the cut is
reported in its place (`: f ( , a_b @` gives `underscore-in-name` at 8-11
although `expected-name` at 6-7 comes first). The kept binder and
unnamed-item reports also assume that no second `--` follows the cut. Each needs its own argument and planted case. The approach that
would close all of them is to lex past the error so the parser sees the real
continuation.
