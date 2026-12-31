---
node: firth.language.types
status: open
created: 2026-12-31
---

# A word cannot leave a type that only its caller knows

Found while writing about 20 larger programs.

```firth
import "std:result.firth";
: fail (forall ρ T; ρ why:Text -- ρ r:Result T Text)
  locals { why } { "bad line: " why prim text.concat Result.error };
```

is refused with `firth.type.undetermined-type-variable`: `T` is in none of the word's
inputs, so no call could say which type it is. Yet `"x" Result.error` and `Option.none`,
written in place, leave such a type, and what is done with the value next decides it, or
the report is `firth.type.undetermined-type-argument`. So a helper that makes an error for
a step of any type is written once for each type. The way round it is to take a value that
has the type:

```text
import "std:option.firth";
import "std:result.firth";
: fail (forall ρ T; ρ none:Option T why:Text -- ρ r:Result T Text)
```

which each caller has to give an `Option.none`. This is a rule and not an oversight:
`dec.generic-words` says that every variable has to be in an input.

## What it would help

Programs that report errors would have one word that builds the message, in place of one
for each type that a step leaves.

## Acceptance criteria

- A decision says whether a call may leave a type open until what follows decides it, as it
  is for `Option.none`, or why not. It amends point 3 of `dec.generic-words` if so.
- If it may, the first word above checks and is used at two types in one program. A call
  whose type nothing decides is refused at the call, with a report that names the variable.
  A word whose variable is in no input and no output is still refused.
- If it may not, the hint of `firth.type.undetermined-type-variable` shows the input to add,
  as above, in place of "an input whose type mentions `T`" alone.

## Traceability

`dec.generic-words`, `spec/surface/syntax.md` section 3, `todo.generic-words`.
