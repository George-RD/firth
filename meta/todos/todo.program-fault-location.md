---
node: firth.toolchain.agent
status: open
created: 2026-12-22
---

# A program's fault names a compiled word, not a place in the source

`firth run` of a program that faults prints one line from the VM, such as

```
firth: host-error/io at count_hlines@0: Is a directory (os error 21)
```

`count_hlines` is the target's spelling of `count-lines`
(`Lowering.mangle`), and `@0` counts compiled instructions. Neither is in the
source. A word on a stack (`firth run --stack`) names no place at all.
A disagreement under `firth test --trace` names its place in the same way, by
the compiled word and instruction.
A private word's name has its file's mark there too: `helper_x2e_x2emid@1`
(`dec.private-names`).

The compiler already emits where every instruction comes from
(`debug_locations` in the compile response), and `firth` holds it. The VM is
the one that prints, since it has the process's streams.

To close: a fault, a limit and a host error under `firth run` name the source
word, file, line and column, with the excerpt `firth check` prints, for a
program and for a word on a stack; tests pin the exact text, one of them for a
fault inside a quotation and one in an imported file. A disagreement under
`firth test --trace` names the source word too, and a private word is named as
its file writes it, with the file where that is another's.

Found while building stage IO-4 of `todo.world-io`.
