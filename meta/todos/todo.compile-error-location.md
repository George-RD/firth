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
does for every checker diagnostic. For `examples/programs/refused/send.firth`
it prints ``examples/programs/refused/send.firth: error: the compiler refused
`deliver`: ...`` with no position.

To close: a compiler refusal carries the source span of the atom it refuses
(the compile adapter already re-elaborates the source and holds every atom's
span in `verifySource`), the compile adapter emits it, and `firth check`
shows it with the same excerpt as a checker diagnostic, with a test of the
exact text.
