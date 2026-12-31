---
node: firth.language.surface
status: open
created: 2026-12-31
---

# The payload of one case needs an arm for every case

Found while writing about 20 larger programs.

```firth
import "std:option.firth";
variant Shape { dot line:Int box:Int ring:Int }

: line-length (forall ρ; ρ s:Shape -- ρ length:Option Int)
  Shape match {
    line [ Option.some ]
    dot [ Option.none ] box [ drop Option.none ] ring [ drop Option.none ] };
```

Only `line` matters here. With six or seven cases most of the word says that nothing
happens. `Shape.is-line` leaves a `Bool` and gives no payload. An arm for the rest was
considered and refused in `dec.data-and-match-syntax`, for a good reason: a case that is
added later would be taken by an arm that was not written for it. The report for an `else`
arm says so. An operation for one case would not have that fault, since it says nothing
about the others.

## What it would help

A program with a variant of many cases would write a word like the one above once for each
case, or not at all.

## Acceptance criteria

- A decision says whether a case with a payload gets an operation that leaves the payload
  as an `Option`, such as `Shape.line-of`, or why not. If so, it settles that `Option` is
  a type of the library and an operation belongs to the language, what a case without a
  payload gets, and what name is taken by it (`firth.type.operation-clash`). It does not
  bring back an arm for every other case unless it answers the reason above.
- If there is one, the word above is the operation alone, with cases written by hand for a
  value of the case and for one of another, and the guide's table of operations has it.

## Traceability

`dec.data-and-match-syntax` (rejected: a wildcard arm), `todo.variant-case-list`.
