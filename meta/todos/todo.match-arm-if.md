---
node: firth.toolchain.agent
status: open
created: 2026-12-31
---

# Report an `if` after the body of a `match` arm as a bracket mistake

Found in review of the change for `todo.closing-bracket-reports`. An arm's body
ends with `]`. Written with `] if`, as a branch of a condition ends, it is
reported as an arm named `if`:

```
import "std:option.firth";
: f (forall ρ; ρ o:Option Int -- ρ r:Int)
  Option match {
    some [ 1 prim + ] if
    none [ 0 ]
  };
```

gives `firth.syntax.arm-binding` at the `if` (line 4, column 23): "The arm `if`
cannot bind its payload to a name here", with the hint to write a name for the
payload in braces. The hint leads away from the mistake. In the last arm the
report is "`}` does not start the body of the arm `if`."
(`firth.syntax.arm-body`). The checker said the same before that change.

## Acceptance criteria

- An `if` straight after the `]` of an arm is reported as one that does not
  belong there, in an arm that others follow and in the last one. The hint says
  to leave it out, and the word type-checks without it.
- An arm whose variant has a case named like another word of the language keeps
  the report it has.
- The expected reports are written by hand, and a wrong place fails the test.
