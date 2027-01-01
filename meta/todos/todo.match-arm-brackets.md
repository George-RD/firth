---
node: firth.toolchain.agent
status: open
created: 2026-12-31
---

# Name the bracket when the `]` of a `match` arm is miscounted

Found in review and in measuring the change for `todo.closing-bracket-reports`.
A bracket mistake at the end of an arm's body leaves brackets that still make
sense, so what comes next is read as an arm or as part of the body. The report
is at or just after the mistake, but it speaks of something else and suggests
nothing about the bracket. In that change's measurement on the repository's own
programs (seed 51337) 22 of 790 changed closing brackets of a body were read as
something else, most of them for this reason.

- `] if` for the `]`, as a branch of a condition ends:

  ```
  import "std:option.firth";
  : f (forall ρ; ρ o:Option Int -- ρ r:Int)
    Option match {
      some [ 1 prim + ] if
      none [ 0 ]
    };
  ```

  The `if` is what is miscounted here: `] if` stands for the `]`. It gives
  `firth.syntax.arm-binding` at the `if` (line 4, column 23 of a file with these
  lines and no margin): "The arm `if` cannot bind its payload to a name here", with
  the hint to write a name for the payload in braces, which leads away from the
  mistake. With the `] if` in the last arm instead, `none [ 0 ] if`, the report is
  "`}` does not start the body of the arm `if`." (`firth.syntax.arm-body`).
- The `]` left out before an arm with a payload, as in
  `ok [ drop 1 error { e } [ ... ]`: "`e` cannot be an element of a sequence
  literal."
- One `]` too many before the end of an arm's body: the next item is taken for an arm ("An arm
  names its case alone").

The checker said the same before that change.

## Acceptance criteria

- Each of the three is reported as a miscounted closing bracket, in an arm that
  others follow and in the last one, with a likely change under the rule of
  `todo.closing-bracket-reports`: the word type-checks with it, and where more
  than one fits the report says so.
- An arm whose variant has a case named like another word of the language keeps
  the report it has.
- The expected reports are written by hand, and a wrong place fails the test.
