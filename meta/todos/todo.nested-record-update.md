---
node: firth.language.surface
status: done
created: 2026-12-22
---

## Goal

A word changes a field of a record from its old value, and a field of a record
inside a record, without naming the record twice
(`dec.data-and-match-syntax` point 1).

Today both spellings do name it twice, or copy it with `dup`:

```
record Item { id:Int qty:Int }
record Order { item:Item paid:Bool }

: restock (forall ρ; ρ i:Item -- ρ i:Item)
  dup Item.qty 1 prim + Item.set-qty ;
: restock-named (forall ρ; ρ i:Item -- ρ i:Item)
  locals { i } { i i Item.qty 1 prim + Item.set-qty } ;
: restock-order (forall ρ; ρ o:Order -- ρ o:Order)
  dup Order.item dup Item.qty 1 prim + Item.set-qty Order.set-item ;
```

Each level adds a `dup`, a read and a write, and reading the wrong record or
setting the wrong level is not always a type error.

An operation `R.update-f` could take the record and a quotation from the old
field to the new one: `[ 1 prim + ] Item.update-qty`, and
`[ [ 1 prim + ] Item.update-qty ] Order.update-item`.

## State

Done: `dec.data-and-match-syntax` point 1 has the operation, its effect and its
lowering. The examples are in `examples/programs/updates.firth`, `orders.firth`,
`results.firth` and `trees.firth`; `src/runtime/vm/tests/record_update.rs`
counts the bytes an update copies. A sequence that is an element of a sequence
is still copied (`todo.sequence-element-update`).

## Acceptance criteria

- A decision states the effect of the quotation: `[ v:F -- v:F ]` at the
  word's row, so that it can use values below it, or on a row of its own; and
  whether it may be `^linear` (`dec.quotation-parameter-rows`,
  `dec.linear-quotation-parameters`).
- It says how the operation lowers to the primitives of `dec.declared-data`,
  with no new atom, and what happens to a field named `update-f`
  (`firth.type.operation-clash`).
- An update two records deep names each record once, with a hand-written
  expected result on the VM and the reference interpreter.
- If no operation is added, the decision says why, and the agent guide shows
  the spelling to use.

## Traceability

`dec.data-and-match-syntax`, `dec.typed-records-and-variants`,
`todo.data-declarations-and-match`.
