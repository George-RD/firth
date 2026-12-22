# Kernel example programs

Programs written as kernel terms, in the JSON form the compiler and the
reference interpreter read, because the types of their values have no source
spelling yet (`todo.first-class-data`): `rows.json` uses sequences of
sequences, `texts.json` sequences of texts and `trees.json` values of declared
types, one of which names itself. A file whose program declares types gives
them in `types`, as a compile request does. Each file says in its
`comment` what its words do and gives its expected results, which are written
by hand. In `rows.json` and `texts.json` a loop over such a value takes a quotation
that holds it; a word's own type can name the value too, as in `trees.json`.

`lake exe firthCliTest` compiles each case and runs it on the VM, on the Lean
target semantics and on the reference interpreter, which must agree and give
the expected result. It needs the `firth` command and the VM, so from a new
checkout:

```sh
lake build firth firthCliTest
(cd src/runtime/vm && cargo build --release --locked)
.lake/build/bin/firthCliTest
```
