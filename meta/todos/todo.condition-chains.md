---
node: firth.language.surface
status: open
created: 2026-12-22
---

## Goal

A word that tries several conditions in turn reads as a list of them. Today each
condition is inside the quotation for "no" of the one before it, so a chain of
five ends in `] if ] if ] if ] if`, and an author must count the brackets:

```text
c 34 prim = [ quote-token ] [
c 91 prim = [ open-token ] [
c 93 prim = [ close-token ] [ other-token ] if ] if ] if
```

`match` does not help: the conditions are on numbers, not on the cases of a
variant, and it has no arm for the rest (`dec.data-and-match-syntax`). Each
level also counts towards the 32 levels a word's quotations may nest.

## Acceptance criteria

- A decision chooses a form, or says why there is none, with programs that
  have such chains rewritten in it (the JSON tool is one).
- A form is written as the kernel's `if`s, with no new rule, and its reports
  name the condition at fault and not an `if` the author did not write.

## Traceability

`dec.data-and-match-syntax`, `todo.branch-shape-types`. `todo.constants-and-cases`
names the chains in `calc` and `json`.
