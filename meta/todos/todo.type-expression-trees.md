---
node: firth.toolchain.elaborator
status: open
created: 2026-12-15
---

## Goal

The elaborator holds a type as a tree, not a string
(`dec.real-software-direction` section 8, work order line 4). Today a source
type is a name (`TypeExpr.name`, `AType.base name`), `Seq Int` is a parser
special case that becomes the string `"Seq Int"`, and nothing can express
`Seq (Seq Int)`, a quotation type or a type variable. Every later language
step needs the tree.

## Acceptance criteria

- One type representation from the parser to the stack-effect checker and
  the diagnostics: base types, `Seq T` with the element type held as a tree
  (so the representation can express `Seq (Seq Int)`; which element types
  the checker accepts does not change here, see below), a declared type by
  name, and room for quotation types and type variables (which
  `todo.quotation-typed-parameters` and `todo.generic-words` fill in). No
  code compares types by formatting them to strings.
- The parser reads a type application generally. `Seq Int` and `Seq Bool`
  parse as applications and mean what they mean today.
- No behaviour change: every program in `examples/`, `stdlib/` and the S7
  references checks as before and exports the same word digests, and the
  exact-text diagnostic tests pass unchanged. A type the language does not
  have yet (`Seq (Seq Int)`, `Seq Text` before `todo.first-class-data`) is
  refused with the existing unknown-type diagnostic, with a test.
- The proof records in `src/proofs/records.json` are unchanged.

## Traceability

`dec.real-software-direction` section 8, first step. Found by the elaborator
survey of 9 to 15 December 2026.
