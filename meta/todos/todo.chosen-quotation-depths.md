---
node: firth.toolchain.elaborator
status: open
created: 2026-12-22
---

## Goal

Some valid programs run a quotation whose effect erasure does not know. They
are refused, which is safe, but the reports mislead.

### An `if` that chooses between quotations of different depths

Both effects are exact and change the depth by the same amount, but one
quotation takes fewer values than the other:

```
: a (forall ρ; ρ x:Int c:Bool f:[ x:Int -- y:Int ] -- ρ r:Int)
  locals { x c f } { 7 x c [ f ] [ [ ] ] if call prim - };
```

This gives `firth.type.quotation-input-mismatch`. Others, with
`locals { x c }` or `locals { x c f }` before each body:

| Body | Code |
| --- | --- |
| `7 x c [ f ] [ [ ] ] if app prim -`, where `app` takes `x:Int f:[ x:Int -- y:Int ]` | `firth.type.callback-mismatch` |
| `x c [ [ 2 prim * ] ] [ [ ] ] if call x prim +` | `firth.elaboration.untracked-local` |
| `x c [ [ 5 6 7 ] ] [ [ dup 5 6 ] ] if call drop drop drop drop` | `firth.type.stack-underflow`, "`drop` needs more values than the stack holds here", which is false: there are four |

`joinValues` (`Erasure.lean`) keeps an effect only when both are equal. The
review of #279 suggests `branchEffect left.effect right.effect` when both are
exact, and an unknown value only when the shallower quotation runs one the
word was given. That has not been built or tested.

The way out is to let both take the same values: `[ locals { y } { y } ]` for
`[ ]`, and `[ locals { y } { y 5 6 7 } ]` for `[ 5 6 7 ]`.

### A body that runs a quotation it finds on the stack

With a value in the way, `[ call ]` is refused:

| Body, after `locals { x f }` or `locals { x f b }` | Code |
| --- | --- |
| `7 x f [ call ] call prim -` | `firth.type.quotation-input-mismatch` |
| `7 x f b [ call ] [ drop ] if prim -` | `firth.type.branch-mismatch` |

The way out is to name the quotation: `7 [ x f call ] call prim -` and
`7 b [ x f call ] [ x ] if prim -`.

## Acceptance criteria

- Each body above is accepted. For `x` = 5, `f` = `[ 1 prim + ]` and a true
  condition, `7 x c [ f ] [ [ ] ] if call prim -` leaves `1`, and with a false
  one `2`; `7 x f [ call ] call prim -` leaves `1`.
- A program that is still refused for a quotation of unknown effect says so,
  names the `if` or the body it comes from, and gives the way out.
- `check_locals_erasure.py --callbacks` generates both kinds.
