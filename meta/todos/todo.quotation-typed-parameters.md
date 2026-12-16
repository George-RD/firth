---
node: firth.language.types
status: open
created: 2026-12-15
---

## Goal

A word can declare that it takes a quotation, with the quotation's type
(`dec.real-software-direction` section 5, work order line 8; roadmap R3).
Today a quotation type cannot be written in a stack effect, so a word like
`each` or `fold` cannot be declared, and a local bound to a quotation is
reported as `firth.elaboration.untracked-local`.

## Acceptance criteria

- A stack effect may name a quotation type, for example
  `f:[ a:Int -- b:Int ]`, as an input or an output. Type variables inside a
  quotation type come with `todo.generic-words`. A quotation type with no
  row uses the word's row variable:
  the quotation sees the caller's stack below its arguments and must leave
  it as it was. No higher-rank rows are added.
- A callback typed at the word's row can be called only when the stack
  above that row holds exactly its arguments. Where the word has working
  values or live locals above the row, the elaborator moves them out of the
  way and back (for example with `dip`, or by packing them with `quote` and
  `compose`); the author does not. The docs state the cost in kernel steps
  of a call made that way as a function of the number of values moved, and
  a test checks the measured cost of an example against it.
- A quotation literal passed to such a word is checked against the declared
  type, with a diagnostic that names the parameter and the mismatch.
- Erasure reads declared effects, so a local bound to a quotation whose type
  is declared is tracked, and `call` on it type-checks. The
  `untracked-local` report remains only where the type is in fact unknown.
- Linearity uses the kernel's two usages. A quotation that captures a
  linear value is `linear`. A parameter the word calls more than once, or
  duplicates or drops, must be `many`; a `linear` quotation parameter is
  used at most once (`call`, `dip` and `compose` consume it, or the word
  passes it on), and the checker enforces that through a parameter as it
  does elsewhere.
- Examples with hand-written expected results: `each`, `fold` and `map-int`
  over `Seq Int` written in Firth and used at two call sites each, with
  locals live at the callback call. Refused cases: a quotation of the wrong
  arity, one that changes the stack below, a `linear` one called twice.
- `spec/surface/syntax.md` and `dec.type-system-specification`'s description
  agree with what is built; the docs describe it (S7 inputs, said in the
  PR).

## Traceability

`dec.real-software-direction` section 5. Needs `todo.type-expression-trees`.
Carries `todo.composite-quotations` where a quotation handles declared data.
