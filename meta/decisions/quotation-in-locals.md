---
id: dec.quotation-in-locals
nodes: [firth.language.surface, firth.toolchain.elaborator]
status: accepted
related: [dec.quotation-parameter-rows, dec.if-in-place, dec.type-system-specification, dec.real-software-direction, dec.agent-development-rules]
date: 2026-12-24
---
# The uses of a quotation held in a local run on one stack

Approved by the coordinating session
(https://claude.ai/code/session_01WyVb4QdvyBkAceWXyZxT9K) under
`dec.real-software-direction`, after independent review. Point 5 of the decision,
the limit, was added on 2026-12-25 at that session's request, and is approved the
same way when the pull request that adds it is merged. Point 5 was amended on
2026-12-26: the values that a word leaves by a quotation of known effect now
count, where its effect changes the row. The amendment is approved when the pull
request that makes it is merged.

## Context

A value on the stack has one type, and a quotation's type says what lies below
the values it takes. Local quotations are not generalised
(`spec/types/type-system.md` section 2.2). So a quotation in a local has one
stack below its inputs. Two uses of the local often need two:

```
: twice (forall ρ; ρ x:Int -- ρ y:Int)
  [ 1 prim + ] locals { x q } { x q call q call };
```

At the first `call` the other copy of `q` lies below `x`, at the second it does
not. The program was refused, with `firth.type.occurs-check` or
`firth.type.callback-mismatch`. So was one that gave `q` to `seq.map` twice, and
one that ran a returned quotation twice (`todo.returned-quotation-reuse`).

For a quotation that a word declares as an input erasure already does what is
needed: it moves the values in its way off the stack around the call and back
(`dec.quotation-parameter-rows`, point 6).

## Decision

1. A word is erased as before first. If the checker accepts it, that is its
   program.
2. Where the checker refuses it, a local that holds a quotation of known effect
   is **parked**: each of its uses runs on the stack below all that the word (or
   the quotation around the block) took or made, with the values above that
   moved away and back as for an input quotation.
   Where erasure sees more than eight such locals run on two stacks, they are
   parked together first. Which others to park is searched for, always from the
   place of the error,
   so the order in which a block names its locals decides nothing. The rule is
   in `spec/surface/syntax.md` section 5.
3. A quotation around a parked local's block pays nothing: it is not itself
   tied to a stack. One that uses a parked local of the word around it is run
   on that local's stack.
4. The new code `firth.type.quotation-two-stacks` names a local and two of its
   uses. It is given when the check gets past the error with a quotation of its
   own at every use, and no longer does once those two uses share one, wherever
   the local is parked, with the others parked as the search left them. So it is
   not a guess from the shape of the error. A refusal that no such pair explains keeps the checker's own report: where the
   quotation takes or leaves a quotation, where erasure does not know its
   effect, and where the pair is not among the locals and uses nearest the
   error (four or eight locals, eight uses).
5. The search has a limit, counted in work, so that the same program has the same answer
   on every machine. The work of checking a kernel program is summed over its own body
   and that of each quotation in it: the operations there, times one more than the most
   values erasure saw on the stack of that body, those that its last operation leaves
   included. A value that erasure sees counts alike whether a literal, a use of a local,
   a call or a branch put it there. It does not see how many values a quotation of
   unknown effect leaves when it runs, so any it adds do not count (see the known cases
   below). It is a
   measure that a machine cannot change, not one of time: a unit took from about 0.04 to
   0.8 microseconds in the words first measured, and more in those cases. Erasing the
   word again, which comes before each check, is not counted. The search may do
   20,000,000 in all, the checks for the report of point 4 included and the first check
   not. A word that reaches it is refused with the checker's first report, which says
   that the search was stopped and what to do, and names no pair of uses, nor an arm of
   a `match`, unless a mistake of the kinds that end the search at once is found, or a
   value is missing, which is then reported instead. Some mistakes in the types of
   quotations are not seen as such yet, so their reports also say that the word may be
   right (`todo.stopped-search-callback-types`). A search that stops at a `match` is reported
   at the `match`, and the report says that it is not known whether its arms are right.
   A word that is checked with an edit, only to say in a report what the edit does, has
   a tenth of that. Where that search stops past the operation that the edit is for, the
   report names the edit and says that the word was not checked to the end, and nothing
   of an error that is left or that the word checks. Where it stops at that operation or
   before it, no edit is named and the report does not say why. To find which arm of a
   `match` is wrong, each arm is checked in its place and the arms are compared in
   pairs. All these checks but the first of each take from one more limit of the same
   size. Once it is spent the report is of the `match`: its arms do not agree or one of
   them is wrong, and it does not say which.
6. The kernel, `Γ`, section 2.2 and the typing rules do not change. `ErasureRel`
   has no new constructor, but it holds of more programs than before: a block
   may now mark any of the names it binds as parked, and the states it relates
   record the stack a parked quotation runs on. So `erase_sound_under`, whose
   text is the same, says less: not which locals are parked, nor that they are
   parked only after a refusal. Nothing accepted rests on that. The checker
   types the program that erasure gives, whichever locals were parked.

## Consequences

- A program that was accepted keeps its kernel program, result and cost, unless the
  search for it reaches the limit of point 5, which came later. Then it is refused:
  the sizes are below.
- One expected result changes. `ElaboratorDiagnosticsTest` expected
  `3 adder locals { q } { 1 q apply 2 q apply }` to be refused with
  `firth.type.callback-mismatch`. It is one of the programs that
  `todo.returned-quotation-reuse` asks for, and is accepted. That report keeps
  a test, with a quotation that never returns.
- Each value moved takes 4 steps and each result put back 1, as for an input
  quotation (`examples/programs/README.md`). `twice` takes 13 steps.
- The criteria of `todo.returned-quotation-reuse` on main are met or replaced
  here, under the same approval: `both`, `twice` and `returned` are accepted with
  the results it states, and its report until then gives way to criteria for what
  is still refused.
- Still refused, each with a way out (`todo.returned-quotation-reuse`): a
  quotation run in the word and also returned to run on any stack, one returned
  twice, and one that leaves a quotation which is run each time, as what it
  leaves is held by no local. So is one used at two types of value, as section 2.2
  has it: `[ some-seq ] locals { q } { 1 q call "a" q call }`. Making a copy of
  the quotation for each use would accept them where it is written in the word.
- The search does not try every choice of locals, so it can refuse a word that
  another choice makes acceptable. Of 6,465 random words that the checker first
  refuses, 5,181 of them from a generator that also writes values of an undecided
  type (`Option.none`, `prim seq.empty`), each was checked against every choice of
  up to nine of its locals. One was refused wrongly, and its report names two uses
  of a local that is not to blame: two others had to be parked.
- **A word that needs parking takes longer to check, whether it is accepted or
  refused.** The word is erased and checked again after each step of the search,
  and more times to find the two uses to report. Each of those takes as long as
  the word itself, which grows with its uses and with the values it moves.
  Parking many at once and asking first whether two stacks can be to blame saves
  most of these checks in many words, but parking at once does not see a use
  inside a quotation, such as `[ q call ]`. The search ends at once at an error
  between two values of different known types, neither a quotation, that an
  operation or a word is given, that the word leaves, or that the two branches of
  an `if` leave. It goes on at the input of a quotation that is run, where the
  value that differs may lie below what the quotation takes, which parking repairs.
- **The limit of point 5 came with a repair of the checker.** Most of the time and
  memory was in a few checks and not in their number: the checker copied the
  whole stack at every operation, and kept the copies. It now shares the parts
  that do not change. The table gives `firth check` before both (at 611210e) and
  after, as processor time and peak memory on a shared machine. Each word holds
  the quotations `[ 1 prim + ]`, `[ 2 prim + ]` and so on, each used twice. Before
  is two runs with 24 held and one with 48, after is three of each:

  | Word | 24 held, before | after | 48 held, before | after |
  |---|---|---|---|---|
  | 1. accepted, `x q call x q call prim + prim +` for each | 0.8 to 1.0 s, 99 MB | 0.2 to 0.3 s, 84 MB | 3.8 s, 459 MB, then past a limit of the compiler | 0.4 s, 106 MB, then the same |
  | 2. row 1 with `t prim +` at the end, `t` a Text | 0.3 s, 97 MB | 0.1 s, 75 MB | 1.8 s, 466 MB | 0.1 s, 81 MB |
  | 3. row 1 with `q0` also returned | 1.8 to 2.2 s, 97 MB | 0.2 s, 75 MB | 17 s, 475 MB | 0.7 to 0.8 s, 81 MB |
  | 4. `x q call x q call` for each, the results left on the stack, then `t prim +` | 0.7 to 1.2 s, 238 MB | 0.1 s, 79 MB | stopped by hand at 2 GB after 8 s | 0.3 s, 112 MB |
  | 5. `x q call drop` for each, then for each again, then `true [ 1 ] [ t ] if` | 1.3 to 1.9 s, 152 MB | 0.1 s, 74 MB | 18 s, 914 MB | 0.2 s, 87 MB |
  | 6. `x q call drop` for each, then for each again, then `q0` returned | 3.6 to 5.1 s, 128 MB | 0.4 s, 74 MB | 102 s, 877 MB | 3.6 s, 89 MB |
  | 7. `x q call` for each, then for each again, all the results added at the end, `q0` returned | 4.1 to 5.8 s, 372 MB | 0.3 s, 78 MB | 83 s, 4,024 MB | 1.6 to 1.7 s, 123 MB |
  | 8. accepted, `x [ q call ] call x [ q call ] call prim + prim +` for each | 6.1 to 6.3 s, 119 MB | 0.7 s, 86 MB | 156 s, 469 MB, then past a limit of the compiler | 5.7 to 6.2 s, 108 MB, then the same |
  | 9. row 8 with `q0` also returned | 4.9 to 5.3 s, 99 MB | 0.5 s, 74 MB | 110 s, 475 MB | 3.6 s, 82 MB |

  All of these end within the limit. Rows 6 and 9 reach it between 56 and 60 held, row 7
  between 60 and 64. Fewer held quotations that are used more often reach it too: 9
  held, used 32 times each with the results left on the stack and one returned. Its
  refusal at the limit took 4 to 6 s and 633 MB, the most memory measured for one. Such
  a word is refused as before, but the report no longer names the two uses. With 60 to
  96 held as in row 9, a refusal at the limit took 7 to 13 s, and with one more
  quotation around each `q call` 9 to 14 s.

- **A word that was accepted can be refused at the limit.** It needs parking and has
  some hundreds or more values on the stack at once. Measured with `0`, row 1 or row
  8 for each held quotation, then `1` n times and `prim +` n times. All were accepted
  and compiled before. With 32 held in row 8 the compiler refuses the word anyway:

  | Held | Shape | accepted with n | refused with n |
  |---|---|---|---|
  | 8 | row 1 | 1,060 | 1,100 |
  | 16 | row 8 | 600 | 700 |
  | 28 | row 8 | 360 | 400 |

  The sizes are the same with a use of a local, `x`, in place of each `1`.

  A word with 2 held is refused when it also runs two quotations of 1,300 such values
  each and its choice of locals takes three checks. The way out is to split the word.
  The check of the kernel's own rules that the compiler makes after this one
  (`dec.kernel-checked-elaboration`) takes these words too, in at most 0.2 s more.
  The coordinating session accepts this loss, and with it the exception in the last
  criterion of `todo.returned-quotation-reuse`: no program of the repository is
  refused, and a larger limit would move these sizes, not remove them. Of
  9,000 words tried, most of them random, none was lost.
  The search that makes calls on the caller's stack, or runs them in place
  (`spec/surface/syntax.md`, section 5.1), takes from the same limit since
  2026-12-26. So less work is left for the report, and a word with some dozens held
  that is refused anyway can get the checker's first report, whose place is not the
  one at fault, where it named the two uses before.

- A word that calls other refused words is checked again for each of them, each
  time with a limit of its own, but the two uses are looked for only once.
  Measured with callees of the caller's own shape:

  | Word | before | after |
  |---|---|---|
  | 12 held and 6 callees, a wrong value at the end | 0.5 to 0.6 s | 0.1 s |
  | 12 held and 6 callees, a quotation left where a number is declared | 3.3 to 3.8 s | 0.5 to 0.8 s |
  | 24 held and 3 callees, one quotation also returned | 14 to 15 s | 1.1 to 1.2 s |
  | 8 held, each used four times, and 6 callees | 4.0 to 4.1 s | 0.7 to 0.8 s |

- A word with row 8 and then a `match` with one wrong arm is refused within its limit,
  and its arms are then checked under a limit of their own. The wrong arm is named with
  36 held and three arms, or 28 held and eight arms. It is not with 40 and three, 32 and
  eight, or 20 and 24, nor with few held and long stacks in the arms: 2 held and three
  arms, two of which have 1,100 values each, or two arms with 1,300 each. The report
  then says that the arms do not agree or that one is wrong. The refusals measured took
  at most 13 s, with 60 arms too, but arms that are all unlike take longer (below). A
  share of the limit for each arm named it in somewhat larger words, but took 58 s with
  26 held and 60 arms.
- The limit does not bound the time of a refusal. These are the known cases, each older
  than the limit. The list is of what was found, not a proof that there are no more:
  - Erasure is not counted, and its time multiplies with the nesting of quotations
    (`todo.nested-quotation-checking-time`). Row 9 with 28 held and each `q call`
    inside 30 more quotations is refused well inside the limit, after 20 to 30 s.
    Without nesting, what erasure takes grew with the square of what a called word
    leaves. That is repaired: 200 times `[ big ] drop`, where `big` leaves 1,000
    values, before row 9 with 28 held, took 48 s and takes 8 s, with 12 of the 20
    million used. The word is still erased once before each check, and two more
    shapes are known to make that slow (the same todo). Each use of a local looks for
    the later uses of it, so a long body full of uses takes time that grows about with
    the square of its length: `x drop` 2,000 times before row 9 with 28 held is refused
    after about 12 s, inside the limit, and `1 drop` 2,000 times after under 2 s. And a
    quotation that takes many values is erased again for each number of values tried:
    8 held after five times `[ [ big ] call [ eat ] call ] drop`, where `eat` takes
    1,000 values, is refused after 39 to 43 s with 0.9 of the 20 million used.
  - Values that erasure does not see do not count (`todo.uncounted-checking-work`).
    `[ call ]` runs a quotation that it finds on the stack, so its effect is not known.
    28 held as in row 9 after `[ [ big ] [ call ] call ... ] drop`, with `1 drop`
    24,000 times in it, is refused after 91 s. With `call` in place of `[ call ] call`
    it stops at the limit after about 4 s. So it does since 2026-12-26 with
    `ap (forall ρ ρ2; ρ g:[ ρ -- ρ2 ] -- ρ2) call`, which took 99 to 105 s before,
    with 6.6 of the 20 million used.
  - The first check of each arm of a `match` and of each comparison of arms is not
    counted (the same todo). So arms that are all unlike take time that grows about
    with the square of their number: 60 arms after `1 drop` 2,000 times took 58 to
    64 s, 30 arms 14 s, with no quotation held.
  - The limit counts operations and not the size of types, so it does not bound a
    check in which the types themselves grow with each quotation run
    (`todo.quotation-type-size`). A word with 12 held, all of them used in
    a chain in each of two quotations (`[ x q0 call x prim + q1 call x prim + ... ]
    call drop`), takes 44 to 62 s and 192 MB, and 206 s with four such quotations.
    The type checker accepts both, and the compiler's check of the kernel's own rules
    then gives up on them (`firth.compile.kernel-check-gave-up`), so they are refused.
    Before the repair both passed 2 GB in the type checker and were stopped by hand.
- Parking many at once can park one that need not be, which costs its uses the
  steps of the moves. It is done only above eight locals.
- In a word with more than four held locals the search can end sooner than it
  could, with a true report of an earlier place.
- That can cost a better report: in a word with many held quotations the
  checker's own report may stand where the new code would apply.

## Alternatives rejected

- **Park every local used twice on a path**, decided before checking. It would
  raise the cost of programs accepted today, whose uses share a stack above
  other values, and refuse some of them, such as one that returns such a
  quotation at that row.
- **Copy the quotation at each use** instead. No values are moved, but a
  quotation that a word returned has no text to copy, so `returned` in the todo
  would stay refused, and the program grows with the uses.
- **Generalise local quotations** (section 2.2). It is a change of the type
  system, and the kernel's rules give a value one type.
