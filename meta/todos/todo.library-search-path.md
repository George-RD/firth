---
node: firth.ecosystem.stdlib
status: done
created: 2026-12-22
---

# A program cannot import a library file outside its source root

Done 22 December 2026 (`dec.standard-library-imports`):
`import "std:decimal.firth";` names a file of the library that comes with the
toolchain, from any directory, and `decimal.firth` is in `stdlib/`.
`examples/io`, `calc` and `allocate.firth` import the library that way. The
report as it was filed:

An import path is relative to the importing file and may not leave the source
root (`dec.multi-file-imports`), which is the program's own directory unless
`--root` says otherwise. So a program anywhere but beside a library file has to
copy it, or be run with a `--root` that holds both. `examples/io/wc.firth` can
import `decimal.firth` because the two are in one directory;
`examples/programs/allocate.firth` needs `--root .` for `stdlib/core.firth`.

That is why the words that turn an `Int` into `Text` and back are in
`examples/io/decimal.firth` and not in `stdlib/`: `firth run wc.firth` has to
work with nothing else on the command line. `examples/tools/calc` could reach
neither, for the same reason, and has its own copy in `lib/`.

To close: a decision on how a program names a library that is not in its own
tree, the loader and the compiler's source binding following it, and
`decimal.firth` moved to the standard library (`todo.standard-library`).
Imports still cannot reach a file the program's author did not name.
