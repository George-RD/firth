---
node: firth.language.types
status: done
created: 2026-12-23
---

## Goal

A quotation held in a local and given to two calls is accepted, or refused with
the true reason, when it reads the stack below its inputs.

```
record Pt { x:Int name:Text }
: f (forall ρ; ρ k:Int p:Pt -- ρ k:Int p:Pt)
  [ [ 1 prim + ] dip ] locals { k p q } { k p q Pt.update-x q Pt.update-x };
```

`firth check` refuses the first `Pt.update-x` and says that the quotation needs
an `Int` on the stack below and that this is not what lies there. An `Int` does
lie there, as the report's own `actual` line shows, and the hint asks for what
the program does. With `[ locals { k v } { v k } ]` as the quotation the report
is `firth.type.callback-changes-stack`, though every type is `Int` and stays in
its place. The same word is accepted with one use of `q`, and with
`locals { q } { q Pt.update-x q Pt.update-x }`, where the values stay on the
stack.

A valid program is refused; none that is wrong is accepted. The operation
`R.update-f` is not the cause: a word `g (v:Int q:[ v:Int -- v:Int ] -- v:Int)`
gets the same report. A likely cause, not traced: at the first call the second
copy of the quotation lies on the stack below, so its row would have to contain
its own type (`src/elaborator/Firth/StackEffect.lean`, where the reasons
`.reads`, `.below` and `.elsewhere` are chosen).

## Acceptance criteria

- Both programs above are accepted, or get the report that a quotation held in
  a local is checked for the one stack it first runs on, with its hint to write
  the quotation again.
- Both are planted cases, with one of a word that is not generated.
- A quotation that needs a type that does not lie below keeps today's report.

## Resolution

Both programs are accepted (`moved` and `moved-by-word` in
`examples/programs/reused-quotation.firth`, with results): each use of the
local now runs on the word's stack (`dec.quotation-in-locals`). The second
program's quotation given to the same word is a case of
`src/elaborator/FirthQuotationTest.lean`, and so is one that needs an `Int`
where a `Bool` lies, which keeps its report.

## Traceability

`dec.quotation-parameter-rows`, `dec.data-and-match-syntax`.
