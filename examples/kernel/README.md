# Kernel example programs

Programs written as kernel terms, in the JSON form the compiler and the
reference interpreter read, because the types of their values have no source
spelling yet (`todo.first-class-data`): `rows.json` uses sequences of
sequences and `texts.json` sequences of texts. Each file says in its
`comment` what its words do and gives its expected results, which are written
by hand. A word's own type cannot name such a value yet either, so a loop over
one takes a quotation that holds it.

`lake exe firthCliTest` compiles each case and runs it on the VM, on the Lean
target semantics and on the reference interpreter, which must agree and give
the expected result. It needs the `firth` command and the VM, so from a new
checkout:

```sh
lake build firth firthCliTest
(cd src/runtime/vm && cargo build --release --locked)
.lake/build/bin/firthCliTest
```
