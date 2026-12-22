---
node: firth.toolchain.compiler
status: open
created: 2026-12-15
---

# A compiler refusal names its word but not where in the source

Found while building `firth check` (`todo.firth-command`). When the compile
adapter refuses a program, `compile_error` carries `code`, `word` and
`message` and nothing else (`failureJson`, `src/compiler/Firth/Compile.lean`
line 448; `Lowering.CompileError` has no span). So `firth check` can name the
file that defines the word but cannot give a line, a column or a caret, as it
does for every checker diagnostic. For
`examples/programs/refused/literal-past-int64.firth` it prints
``examples/programs/refused/literal-past-int64.firth: error: the compiler
refused `one-past-largest`: ...`` with no position.

To close: a compiler refusal at an atom carries the source span of that atom
(the compile adapter already re-elaborates the source and holds every atom's
span in `verifySource`); a refusal of a whole word or dictionary (a target
bound, a missing entry) carries the word's declaration span, or explicitly
no position. The compile adapter emits that location, and `firth check`
shows it with the same excerpt as a checker diagnostic, with tests of the
exact text for both forms.
