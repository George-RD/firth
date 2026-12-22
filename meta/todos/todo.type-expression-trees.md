---
node: firth.toolchain.elaborator
status: done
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

## Progress

The work is in two pull requests (the elaborator design, row A1 then A2).

- A1, types as trees (branch `claude/type-expression-trees`): the parser
  reads a type application generally into a `TypeTree`
  (`src/elaborator/Firth/TypeSyntax.lean`), and the checker holds
  `AType.con name args usage` (`src/elaborator/Firth/Types.lean`), checked
  against a type table (`sourceTypeTable`, `TypeInfo`) that accepts the same
  types as before. `Seq (Seq Int)` and `Seq Text` are refused with the
  unknown-type diagnostic, with tests. Accepted programs, their digests and
  the proof records are unchanged. The evidence: a before/after run of
  `firthElaborate` over 7,075 requests (every `.firth` file under
  `examples/`, `stdlib/` and `eval/`, every S7 solution and 52 probes), in
  which only 17 probe outputs differ; `update_kernel_exports.py --check`;
  and `update_proof_records.py --check` with `records.json` byte-identical
  to main's (`cmp`), after #272 took the world primitive names off the
  elaborator's types.
- For B1 and C1/C2: some matches over the new types end in a wildcard arm,
  so a new constructor (`AType.var`, `AUsage.param`, `TypeTree.quotation`)
  falls into it with no compile error. Visit each when adding one:
  `unifyType`'s last arm (`| _, _ => failAt`, so `var a` against `var a`
  would be refused) and `literalType` (`StackEffect.lean`); `legacyName?`,
  `renderUsage` and `renderArgument` (`Types.lean`); `TypeTree.render`
  (`TypeSyntax.lean`); `isConcrete` and `sameShown` (`Types.lean`); and
  `withCallAccount` (`Pipeline.lean`).
- A2, no string comparisons (branch `claude/type-trees-no-strings`): the
  walk over a word's body (`Account.lean`), erasure's branch reports
  (`Erasure.lean`), the pipeline's edits (`Pipeline.lean`), the `locals`
  order report (`Names.lean`) and the agent's diagnostics
  (`ElaboratorDiagnostics.lean`) hold `AType`s. A report compares types with
  `AType.sameShown`, which takes two types as one when they read the same,
  and `UnknownReason` chooses the unknown-type hint. What is left of type
  names is display (`renderType`, `TypeTree.render`, `sourceTypeNames`) and
  the boundary encodings (`legacyName?`, `ofLegacy`, the target's type
  names).
