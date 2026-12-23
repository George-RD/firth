---
node: firth.toolchain.agent
status: open
created: 2026-09-28
---

# Name the author's operation, not the checker's, in type errors

Found while checking the branch-mismatch fixtures from run 7
(`eval/s7/runs/2026-09-28-haiku-c6a964a/haiku-firth-2`). After the edit
each branch-mismatch report suggests, the next report is often about code
the checker wrote, not the author:

- `firth.type.quotation-compose-mismatch` names a `compose` the author
  never wrote, shows erasure's quotation effects with type variables, and
  has an empty hint. Where the cause is a word or primitive in the
  quotation handed values of known types it does not take, as with
  `i xs prim seq-int.at` in a branch, the report is now at that operation
  (all 8 recorded compose reports, `Account.firstMisfed`). It remains
  where the walk cannot follow the body or does not know the types.
- `firth.type.stack-underflow` from erasure can name a `swap` that erasure
  inserted to reach a local.
- A word or primitive handed fewer values than it takes, as the body is
  written, is now reported there with what it takes and the values it gets
  (`Account.firstMisfed`, `Account.ofShortCall`), where the checker had
  refused a `dip` or `compose` erasure wrote: on runs 10 and 11, 59 of the
  62 `dip` reports and 5 of the 19 `compose` reports. Where the values
  written just after it are for its last inputs by name or type, an edit
  moves them before it. Where each input missing is named like a local of
  its type and the values present fill the others in one way alone, an
  edit writes those locals in their places (`unpushedEdit`):
  `locals { xs ys } { 0 0 dot-helper }` gets `xs ys 0 0 dot-helper`. On
  runs 10 to 12 that states an edit on 53 of the 99 distinct reports that
  named the locals in scope without one. Still open: 14 `compose` and 3
  `dip` reports the walk cannot follow, and the 46 such reports left: 10
  on a primitive, whose inputs have no names, and 36 on a word, where the
  values present do not fill the other inputs in order by type, or fill
  them in more than one way, or an input missing is not a local.
- A word or primitive handed values it does not take is reported with each
  value's source, and with an edit that reorders them where they were
  pushed one after another and their names and types say where each goes.
  No edit is stated where a value was copied with `dup`, comes from below
  a branch, or where values of one type could go either way (the report
  then says which values are certain); 29 of the 71 recorded reports name
  the values without an edit. A refused `if` keeps its own account even
  when an operation in a branch is handed values of the wrong type.
- A branch-mismatch report whose operation is inside a quotation in the
  branch points `at:` the outer `if`. It now says which quotation holds the
  operation where one path leads there: "in the true branch of the `if` at
  line 72, column 39", or the quotation run by `call` or `dip` at a line
  and column. Where the
  two paths of an inner `if` reach the same operation, it still says only
  "inside a quotation in that branch" (keep-positive 19:5 and longest-run
  23:15 in the #164 review).
- The branch account (`Account.lean`) compares values by label. In the
  branch-mismatch hint, a value a branch takes and one it leaves with the
  same label ("the result of `prim +`") count as one value put back, which
  can blame the wrong branch (the cec3707 ledger answer 1 in the #164
  review, where the hint still came out right). Giving each walk entry an
  identity, such as a counter, instead of comparing labels would fix it.
- The branch account falls back where the paths of an `if` nested in the
  refused `if`'s branch first reach below differently (7 of the recorded
  reports in the #166 review: keep-positive, count-distinct twice,
  longest-run-loop twice, allocate-batch, 470c6d0 longest-run answer 3).
  Where one path takes a value that is not there and the other does not,
  the report now names that path's operation (fillb, and 21 other
  reports over the eval corpus). It still falls back where both paths
  reach below, differently, with every value there; the report could name
  both paths' operations instead. Before the refused `if`, such an `if`
  still makes the report fall back, since the values the refused `if`'s
  branches find would be one path's (run-loop, 8ea4a1d haiku-firth-1
  answer 2).
- An `if` before the refused one whose paths leave stacks of different
  lengths in the walk makes the report fall back, even where the checker
  sees the same depth. `take` pads a stack short of a value with "a value
  that is not there", and a stack atom keeps that placeholder on the stack:
  in 470c6d0 longest-run answer 2, `find-longest`, the true path
  `[ drop count 1 prim + ]` leaves 1 value and the false path
  `[ swap drop 1 ]` leaves 2, one of them the placeholder for a value
  inside `locals` that the walk cannot name, so the merge's length check
  loses the walk (#166 review). Following the true path when only the
  lengths differ gets main's account back, but describes a path that may
  not run; the fix is to account for the placeholder at the merge.
- The branch account labels a local by its name alone, so where a
  quotation that names an outer local runs inside a `locals` block that
  binds the same name again, two values both read `a` (`locals { a b c }
  { c [ [ a ] b locals { a } { call prim seq-int.push } ] [ b ] if }` in
  the #166 review). The types are those where the quotation was written,
  but the report cannot say which `a` it means.
- `firth.name.locals-order` (#165) states an edit when the edited word is
  refused no earlier in the source than the word as written. That compares
  only first errors, so an edit can add an error hidden behind an earlier,
  independent one: for inputs `xs:Seq Int n:Int`,
  `locals { xs } { true prim + drop xs prim seq-int.at }` is told to start
  the body with `n`, and once `true prim + drop` is removed the body is
  refused (review of #165). Stating only edits whose word is accepted moves
  23 of the 40 recorded refusals to the fallback. The reviewer's suggestion:
  keep the edit and add "after this edit, `w` is still refused at L:C".
- `firth.type.invalid-signature` reads "`this operation` failed the check
  firth.type.invalid-signature; the stack before it is (empty)." for a word
  whose declared stack effect is not a valid signature (for example
  `(forall r; x:Int r -- r)`, whose row variable is not `ρ`). The report
  should name the word and say what in its signature is wrong. Its callers
  are now reported as `firth.type.unchecked-word`, which names the word.
- Two `^linear` quotations left in different orders by an `if` inside a
  branch are reported at the outer `if`, with the advice to use each in both
  branches, which the program already does (review of `dec.if-in-place`). With
  `f` and `g` such quotations and `c` and `d` Bools:

  ```firth
  locals { f g c d } { d [ c [ f g ] [ g f ] if ] [ f g ] if locals { p q } { 1 p call q call } }
  ```

  Written as `[ c [ f g ] [ g f ] if ] call`, it is reported at a `compose`
  the source does not have. Both should give the report of a plain `if` that
  does this, at the inner `if` (`linearLeft` in `StackEffect.lean`, which is
  set only where the two branches are compared). A `match` in a branch is
  likely the same; it was not tried.
- The stacks printed for an `if` in a `locals` block hold the block's locals,
  as erasure left them, and a branch that uses a local is shown as taking
  values (the same review). For inputs `z:Int x:Int c:Bool`,
  `locals { x c } { [ x ] [ 0 ] if }` (a forgotten condition) says the stack is
  "ρ Int Bool Int [ .. _ -- .. ] [ .. _ _ -- .. Int ]", where the author has
  only `z` and two quotations. For inputs `h:Int a:Int`,
  `locals { h a } { h a prim < [ a 0 prim = [ "q" ] [ "z" ] if ] [ h ] if }`
  says "Below the condition and the two quotations the stack is ρ Int Int",
  where the author has nothing there. Place, code and hint are right. The
  locals should be left out or marked as locals.
- A `^linear` quotation handed, inside a further quotation in a branch, to a
  word that may run it many times is reported at the `if` as "copies or drops
  a value", with the advice to use it once in both branches, which the program
  already does (last review of #302; main before it gives a false cause too).
  With `up` taking `f:[ x:Int -- y:Int ]` and `lup` the same with `^linear`:
  `i c [ h lup ] [ [ h up ] lup ] if` for a linear `h`, and
  `[ [ up ] call ] [ call ] if` on the stack. The report should be
  `firth.linearity.callback-captures-linear` at `up`, as it is one level up.
  Outside an `if`, the same body is reported at a `compose` nobody wrote.
- In stack form, where the branches also leave different numbers of values, as
  in `true [ 1 swap up prim + ] [ swap ] if`, the report says the same instead
  of naming `up` or the depths (same review; the same before #302).

## Goal

Each of these reports names the operation as written and the values it
gets by their sources, as the branch-mismatch report now does, with a
hint whose edit makes the fixture check. Each case above becomes a
fixture.
