---
node: firth.ecosystem.stdlib
status: open
created: 2026-12-24
---

# A quotation gets its value above what it names

A quotation given to a word such as `result.map` gets its value above what it names, so
a word that takes them the other way round needs a `swap`:
`[ stock swap put-product ]` in `examples/tools/inventory/reading.firth`, where
`put-product` takes the stock and then the product. `[ source swap fraction ]` in
`examples/tools/json/number.firth` and `[ text swap count-one ]` in
`examples/tools/count/counts.firth` are the same.

## Acceptance criteria

- A form that needs no `swap` is decided on, or `docs/firth-agent-guide.md` says in
  which order to declare the inputs of a word that is called this way, with an example.
- The programs above follow it.

## Traceability

Found while writing `inventory` (`todo.real-programs`).
