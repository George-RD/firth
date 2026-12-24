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

An image that is too large is worse off: the refusal blames the first word of the
program, whichever it is. With `small` written above `large`, whose text of 1,048,577
bytes is what does not fit:

```text
big.firth: error: the compiler refused `small`: target admission bound exceeded: the
program's image is 1049032 bytes, and the VM loads at most 1048576
  word: small
```

A program of 4097 words blames its first word too. Such a refusal names no word, or for
the size of the image the words that take the most of it.

To close: a compiler refusal at an atom carries the source span of that atom
(the compile adapter already re-elaborates the source and holds every atom's
span in `verifySource`); a refusal of a whole word or dictionary (a target
bound, a missing entry) carries the word's declaration span, or explicitly
no position. The compile adapter emits that location, and `firth check`
shows it with the same excerpt as a checker diagnostic, with tests of the
exact text for both forms.
