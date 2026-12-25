---
node: firth.toolchain.compiler
status: open
created: 2026-12-16
---

## Goal

The compiler admits a program whose image the VM cannot load. The two sides
measure different things.

The "Progress" section says what is done. The text below describes the state
before that.

- The VM's admission (`validate_image_resource_bounds` in
  `src/runtime/vm/src/resource_bounds.rs`, called by `validate_image`)
  bounds the number of words in the image to `MAX_INSTRUCTIONS`, 4096
  (`image.words.len()`), and code and capture vector lengths and quotation
  nesting. It also measures every literal's payload bytes and the total
  encoded size of the image against `MAX_BYTES`, 1 MiB (`measure_value`,
  `measure_bytes`, `measure_add`).
- The compiler's admission (`Target.boundViolation` and
  `quotationViolation`) mirrors only each word's vector lengths and
  nesting. It does not check the number of words (neither
  `Lowering.prepareWord` nor `Compile.lean` compares the dictionary length
  with `Target.maxInstructions`), and it measures no payload and no total
  size. So a 4097-word image passes the compiler and is refused by the VM
  however small it is (read from the code, not reproduced).

Separately, the `vm-run` adapter refuses a raw request over
`MAX_INPUT_BYTES`, also 1 MiB, as `input-too-large`, before it decodes
anything (`main.rs`, `adapter_response.rs`). The request holds the image
together with the caller's initial stack.

Reproduced on 16 December 2026 at the text-values PR (#268). A word that
returns a `Text` literal of 1,048,577 ASCII bytes, called by `: n ( --
r:Int^many ) big prim text.len ;`, gives this:

- `firth_run.py check`: success.
- `firth_run.py run --entry n`: the compiler succeeds, then `firth-vm`
  refuses the request with `input-too-large` ("the request exceeds the input
  bound").

A `Seq Int` literal of more than 131,072 elements reaches the same limits
the same way, so the gap predates text. A per-literal payload bound would
not close it, because many smaller literals can together exceed the total.
The compiler needs the size of the image's canonical encoding.

These 1 MiB request and image bounds are runtime ingress bounds that both
executors share. The conformance and production executors load images
through the same `validate_image`, and the production executor checks its
initial stack with the same `validate_initial_stack`. R4 (a runtime
without the oracle's limits, `todo.vm-production-executor`) may change
them. Any such change must update the compiler's admission check and these
ingress checks together.

## Acceptance criteria

- (a) Image bound. The compiler refuses, with a stated reason, an emitted
  image whose canonical encoding exceeds the VM's image bound (the total
  that `validate_image_resource_bounds` measures). Alternatively, the VM's
  image limit changes so that every image the compiler admits loads. A
  test compiles a program just under the bound, which loads and runs, and
  one just over it, which the compiler refuses. Both use a `Text` and a
  `Seq Int` literal, with sizes worked out by hand. A planted bug (the
  check removed) fails the over-bound case.
- (b) Request bound. The adapter's raw-request limit (`MAX_INPUT_BYTES`) is
  a transport bound. It covers the image together with the caller-supplied
  initial stack, so it is not a property of the compiled program and the
  compiler does not enforce it. The documentation of `vm-run` (target
  specification and getting-started) states it separately from the image
  bound, including that a large initial stack can exceed it with an
  admissible image.
- (c) Word count. The compiler refuses, with a stated reason, an image of
  more than 4096 words, the VM's `MAX_INSTRUCTIONS` (or the two limits
  change together). A test compiles a 4096-word program, which loads, and
  a 4097-word one, which the compiler refuses. A planted bug (the check
  removed) fails the 4097-word case.

## Progress

The compiler refuses an image over 1 MiB and one of more than 4096 words
(`Target.imageViolation`, `firth.compile.target-bound-exceeded`), since `firth
run` hands the VM a whole image (`todo.world-io`, IO-4). `firth run` and `firth
test` tell `vm-run` how large their request is, and only the memory of the machine
limits it (`dec.firth-test-limits`). `firthCliTest` runs
the largest image that fits, with a `Text` literal, and has one byte more
refused; `FirthCompilerTest` checks 4096 and 4097 words against the bound, and
that the compiler refuses the second.
(b) is met by that: the 1 MiB is only the default of `vm-run`, and the
target specification states it apart from the image's.
Still open: under a raised `--max-request`, a declared type with very many cases takes
the VM quadratic time to decode before it refuses the image; only a direct caller of
`vm-run` can send one. And the same with a `Seq Int` literal, and a test of a 4096-word program
that is loaded by the VM. Its request takes 1,711,062 bytes, which `firth` can now
send.

Two more fixed limits of an image, which the compiler and the VM share and which rows R4
and R5 of `docs/roadmap.md` name: 4096 instructions in the body of a word or of a
quotation, and 32 levels of quotations written inside each other. A program over one is
refused with `firth.compile.target-bound-exceeded`. Quotations that a run builds can nest
deeper. Done is that a program of any size its memory allows compiles and loads, or a
decision that keeps the limits and gives the largest program they are meant for.

## Traceability

Raised in review of PR #268 (text values). `Text` literals make the gap
easy to reach, but the text-values PR does not cause it.
