---
node: firth.toolchain.elaborator
status: done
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

Done. `parse` parses the tokens read before the lexical error, leaves out an
end-of-input report from that truncated parse, and reports the earliest of the
underscore report, the lexical error and the parse error (ties in that order).
Both acceptance criteria are cases in `src/elaborator/FirthParserTest.lean`:
the `Bool` and `a_b` programs, and the truncated stack effect, bracket and
refinement cases (`: f ( -- r:Int @ ;`, `: f ( -- r:Int ) dup [ @ ;`,
`: f ( -- x:Int{positive @ } ) ;`).

A stack effect that the lexical error cuts before its `)` is validated as far
as it goes, and an error the cut cannot change is reported when it comes
first: `: f ( -- x:Int -- @ ) ;` (multiple-separators), `: f ( -- Bool @ ) ;`,
`: f ( Bool -- x:Int @ ) ;` (unnamed-stack-item) and
`: f ( forall r x:Int @ ) ;` (missing-forall-separator). `missing-separator`,
an unterminated refinement and a binder list or item cut short are not
reported, since the rest of the source may fix them: `: f ( x:Int @ -- ) ;`,
`: f ( x: @ ) ;` still report the lexical error. The cases are in
`runFirstErrorTests` in `FirthParserTest`.
