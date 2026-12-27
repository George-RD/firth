---
node: firth.runtime.vm
---

# Firth v0.1 VM target specification

Status: target contract for v0.1. This document is normative for the target
machine and is written so that an independent implementation can produce the
same observable results. The Lean kernel specification remains normative for
kernel behaviour; this VM is trusted but unverified, so a mismatch is a VM
defect, not a new language meaning.

## 1. Scope and invariants

The VM executes compiled kernel terms from the frozen
`files/firth-kernel-spec-draft.md`. Its only dynamic data structure is one
value stack. It has no observable return stack, environment, mutable variables,
garbage collector, scheduler, or implicit effect channel: an effect happens
only in an I/O primitive, which takes the linear `World` (§4, "Host
interface"). Quotations are
values, and dictionary words are the sole source of recursion. Concurrency,
foreign calls, and effectful patch compatibility are outside v0.1.

An implementation may use private call frames or an instruction pointer stack
to implement bounded execution, but those are administrative state. They must
not be inspectable, serialised as language values, or alter the result of a
well-typed program. The observable state is the value stack, the active word
image, the terminal outcome, and the cost report.

## 2. Value and instruction representation

The target value algebra is:

```text
Value ::= Int(i64) | Bool(bool) | Bytes(bytes) | Quotation(Code[], Captures)
        | PrimitiveValue(tag, bytes) | World | Data(data)
```

`Data` holds a value of a data type that is not `Int` or `Bool`, which have
forms of their own:

```text
data ::= unit | text(bytes) | seq(T, item*) | node(N, c, item*)
item ::= Int(i64) | Bool(bool) | data
T    ::= Int | Bool | Unit | Text | Seq(T) | @N
```

Every item of a `seq(T, ...)` has the type `T`, and the value says what `T`
is, so an empty sequence has one type too. A `node` is a value of the declared
type `N`: the index `c` of its case, from 0 in the order declared, and a value
for each field of that case, of the field's type. An image states the types it
declares (section 7). Data values are `many`. Their types
nest at most 33 deep, one deeper than the type in a primitive's key: the VM
refuses a deeper one with `NestingLimit`, and a sequence with an item of
another type with `InvalidLiteralEncoding`. How an implementation holds them,
packed or shared, is not observable.

A declared type may name itself, so a value of a small type can nest to any
depth. A value from outside, in an image or an initial stack, nests at most
100,000 levels (`MAX_VALUE_NESTING`), where a sequence counts one and a node
two, as in its JSON; past that an image is refused with `NestingLimit` and a
request with the error `depth-limit`. The compiler and the Lean runners, which
recurse over a value, keep the same bound. A value that a program makes has no such
bound. Dropping, comparing, copying, encoding and writing out a value use no
native recursion over it.

`PrimitiveValue` is reserved for values declared by the shared primitive
registry `Gamma`; it is not a licence for host-specific values. The initial
registry must provide canonical serialisation and deterministic transitions.
Linear values other than `World` are represented by the registry's tagged
value form and are moved, never implicitly copied or dropped. The default registry
has no `many` value in that form. Literal encoding can produce only `many`
base values. `World` has no
payload in the target. In the kernel its value carries the state of the
outside (specification section 7); here that state belongs to the host the
run was given, and the value is a marker (`WorldMarker` on the administrative
stack) that keeps its place, so `swap`, `dip` and `quote` treat it as any
other linear value. A reported stack shows it as `world`. A run has at most
one, which it is given at the start: an image or a caller's initial stack that
holds one is refused as a `malformed-instruction`, since neither can say what
state it stands for. The Lean model of this target
(`src/compiler/Firth/TargetSemantics.lean`) has no host, so there the value
carries the state; its canonical encoding is the marker's.

A quotation is immutable `Code[]` plus an ordered vector of owned capture
slots. `PUSH_CAPTURE i` moves slot `i` onto the value stack exactly once. A
linear capture therefore makes the quotation linear and a second execution
traps with `resource-fault`; a many capture may be copied according to its
declared usage. This is the target representation of the kernel's quotation
ownership footprint.

The canonical encoding is the versioned, length-delimited wire format frozen
in §7. Quotation code uses the instruction encoding below recursively. Canonical encoding is for
images, traces, and differential comparison; pointer identity is never
observable. Unknown tags, truncated lengths, and trailing bytes are malformed
input traps.

The v0.1 instruction set is deliberately small:

```text
PUSH_LITERAL  literal
PUSH_QUOTE    QuotationCode
PUSH_CAPTURE  capture-index
DUP
DROP
SWAP
CALL
DIP
COMPOSE
QUOTE
IF
CALL_WORD    Name
PRIM         PrimKey
PICK         depth
ROLL         depth
```

`PICK` and `ROLL` were added after the other opcodes, so their numbers (13 and
14) extend the table without renumbering it. An older VM refuses an image that
uses them at decode, as an unknown opcode, rather than running it.

`PUSH_LITERAL` and `PUSH_QUOTE` are the target forms of kernel literal and
quotation construction. `PUSH_CAPTURE` is the one additional instruction
needed to make `quote` executable without cloning linear values. `CALL_WORD` resolves a dictionary name at execution
time. `PRIM` dispatches through the versioned deterministic `Gamma` registry.
A primitive's name is looked up when its instruction runs, as a word's is.
Image validation checks only that a word's name is canonical and that a
primitive's is a key. A name or key that is not there traps with `unknown-primitive` or `unknown-word` at that instruction, so
an image whose unused word or untaken branch names one still runs. (The
production executor looks names up at load and keeps the trap for the run. A
patch is stricter: hook 3 of section 6 refuses a body that names a word or
primitive which is not there.)
There are no arithmetic, branch, load/store, return, or host-I/O instructions:
those are primitives or higher-level words, which keeps the trusted decoding
and dispatch surface auditable.

## 3. Total kernel lowering

Compilation is structural and deterministic. For a kernel atom `a`, `lower(a)`
is exactly one of the following instruction sequences. Concatenation lowers by
concatenating sequences in source order; an empty program lowers to an empty
sequence.

| Kernel atom | Target sequence | Required precondition and result |
| --- | --- | --- |
| `lit c` | `PUSH_LITERAL c` | Pushes `c`; `c` is a canonical many literal. |
| `[p]` | `PUSH_QUOTE lower(p)` | Pushes an immutable quotation. |
| `dup` | `DUP` | Duplicates the top many value; linear values trap. |
| `drop` | `DROP` | Removes the top many value; linear values trap. |
| `swap` | `SWAP` | Exchanges the top two values, preserving ownership. |
| `pick n` | `PICK n` | Copies the many value `n` below the top to the top; a linear value traps. |
| `roll n` | `ROLL n` | Moves the value `n` below the top to the top, keeping the others in order. |
| `dip` | `DIP` | Consumes `v, quotation`; runs quotation below `v`, then restores `v`. |
| `call` | `CALL` | Consumes a quotation and runs it on the current stack. |
| `compose` | `COMPOSE` | Consumes two quotations and pushes their concatenation. |
| `quote` | `QUOTE` | Quotes the top value as a one-slot capture and `PUSH_CAPTURE 0`; moves ownership as specified by the kernel. |
| `if` | `IF` | Consumes `Bool` and two equal-effect quotations, running the selected one. |
| `w` | `CALL_WORD name(w)` | Resolves and runs the current definition of `w`. |
| `prim π` | `PRIM key(π)` | Applies deterministic `delta_pi` from `Gamma`, or calls the host once for an I/O primitive. |

The default registry is target Gamma version 15 (adapter `gamma_version` "0.15").
Version 1 (adapter "0.1") had integer addition as its only pure primitive, version 2
("0.2") added the other arithmetic and comparison primitives, version 3
("0.3") added sequences, version 4 made kernel integers signed, version 5
added the Boolean `and`, `or` and `not`, version 6 added Euclidean
integer `div` and `mod`, version 7 added the sequence element replacement
`seq-int.set` and `seq-bool.set`, version 8 added the comparisons
`<=`, `>` and `>=`, version 9 added the `Text` type and its eight
primitives, and version 10 made the reference registry checked: the
reference interpreter faults wherever the VM traps on an integer result
outside `i64`, lengths included (`dec.int64-arithmetic`). The target
registry's own primitives did not change in version 10; both versions moved
so that a request or image tagged for the unbounded reference is refused.
Version 11 removed `makeWorld` and `consumeWorld`, which no source program
could name (`dec.world-primitives`). Value tag 1 stays registered as an opaque
linear value that no primitive makes or takes. Version 12 added the eight I/O
primitives (`dec.vm-host-interface`). Version 13 names a primitive by a
structured key in place of a flat name (`dec.primitive-keys`); no
primitive's result changed. Version 14 has the sequence primitives and `eq` at
every data type, `slice` and `concat` among them, and data values in place of
the value tags 2, 3 and 4 (`dec.generic-sequences`). No earlier primitive's
result changed. Version 15 adds declared types, which an image states in a
section of its own, their values, and the `node` primitives, and spells the data
types of a word type as a key does, `Seq(Int)` and `@Row`
(`dec.declared-data`). No earlier primitive's result changed.

The operand of `PRIM` is a string: the one spelling of a primitive key.

```text
key  ::= "int." ("add" | "sub" | "mul" | "div" | "mod")
       | "cmp." ("lt" | "le" | "gt" | "ge")
       | "bool." ("and" | "or" | "not")
       | "eq[" T "]"
       | "seq." ("empty" | "len" | "at" | "set" | "push" | "slice" | "concat") "[" T "]"
       | "text." ("len" | "at" | "slice" | "concat" | "lt" | "to-bytes" | "from-bytes")
       | "node.make[" N "," c "]" | "node.get[" N "," c "," i "]"
       | "node.put[" N "," c "," i "]" | "node.case[" N "]"
       | "io." ("read-line" | "read-all" | "write-out" | "write-err"
                | "arg-count" | "arg" | "read-file" | "write-file")
T    ::= "Int" | "Bool" | "Unit" | "Text" | "Seq(" T ")" | "@" N
N    ::= name | name "(" T { "," T } ")"
name ::= an ASCII letter, then ASCII letters, digits, "-", "?", "!" and "."
c, i ::= a decimal number below 2^32, with no leading zero
```

There are no spaces, and parentheses nest at most 32 deep. The name in `N` is
none of `Int`, `Bool`, `Unit`, `Text`, `Seq` and `World`. Any other operand
is a `malformed-instruction`, refused when the image is decoded and, in an
adapter request, as an `invalid-request`. A key the registry does not have is
well formed and an `unknown-primitive`: those are the keys that name a type the
image does not declare, or a case or field its declaration does not have. A
literal or a word type that names an undeclared type is refused when the image
is decoded.

Changing the registry bumps both versions, so an image or request tagged with an older
registry is refused rather than run under a different one. The pure
primitives of the default registry act on signed kernel integers, carried as
target `i64` values:

| Source | Target | Effect |
| --- | --- | --- |
| `prim +` | `PRIM int.add` | `Int Int -- Int`; a result past `i64` is a `primitive-fault`. |
| `prim -` | `PRIM int.sub` | `Int Int -- Int`; a result past `i64` is a `primitive-fault`. |
| `prim *` | `PRIM int.mul` | `Int Int -- Int`; a result past `i64` is a `primitive-fault`. |
| `prim div` | `PRIM int.div` | `Int Int -- Int`; the Euclidean quotient `q` of `a b` (`a = b*q + r`, `0 <= r < abs(b)`), as Lean's `Int./`. A zero divisor, and `i64::MIN -1` (quotient past `i64`), are a `primitive-fault`. |
| `prim mod` | `PRIM int.mod` | `Int Int -- Int`; the Euclidean remainder `r`, never negative, as Lean's `Int.%`. A zero divisor is a `primitive-fault`; `i64::MIN -1` gives `0`. |
| `prim <` | `PRIM cmp.lt` | `Int Int -- Bool`. |
| `prim <=` | `PRIM cmp.le` | `Int Int -- Bool`; for `a b`, whether `a` is at most `b`. |
| `prim >` | `PRIM cmp.gt` | `Int Int -- Bool`; for `a b`, whether `a` is greater than `b`. |
| `prim >=` | `PRIM cmp.ge` | `Int Int -- Bool`; for `a b`, whether `a` is at least `b`. |
| `prim and` | `PRIM bool.and` | `Bool Bool -- Bool`. |
| `prim or` | `PRIM bool.or` | `Bool Bool -- Bool`. |
| `prim not` | `PRIM bool.not` | `Bool -- Bool`. |
| `prim text.len` | `PRIM text.len` | `Text -- Int`; the number of bytes. A length not below 2^63 is a `primitive-fault`. |
| `prim text.at` | `PRIM text.at` | `Text Int -- Int`; the byte at an index, from 0 to 255. A negative index, or one at or past the length, is a `primitive-fault`. |
| `prim text.slice` | `PRIM text.slice` | `Text Int Int -- Text`; for `t s e`, bytes `s` up to but not including `e`. Unless `0 <= s <= e <= length`, a `primitive-fault`. |
| `prim text.concat` | `PRIM text.concat` | `Text Text -- Text`; the lower operand's bytes, then the upper's. |
| `prim text.lt` | `PRIM text.lt` | `Text Text -- Bool`; bytewise lexicographic order, bytes compared as 0 to 255, a proper prefix first. |
| `prim text.to-bytes` | `PRIM text.to-bytes` | `Text -- Seq Int`; the bytes, each from 0 to 255. |
| `prim text.from-bytes` | `PRIM text.from-bytes` | `Seq Int -- Text`; the text with these bytes. An element outside 0 to 255 is a `primitive-fault`. |

The families have a primitive at each data type `T` whose declared types the
image declares. None of them faults except where the table says so:

| Target | Effect |
| --- | --- |
| `PRIM eq[T]` | `T T -- Bool`; whether the two are the same value, item by item. |
| `PRIM seq.empty[T]` | `-- Seq T`. |
| `PRIM seq.len[T]` | `Seq T -- Int`; a length not below 2^63 is a `primitive-fault`. |
| `PRIM seq.at[T]` | `Seq T Int -- T`; a negative index, or one at or past the length, is a `primitive-fault`. |
| `PRIM seq.push[T]` | `Seq T T -- Seq T`; appends at the end. |
| `PRIM seq.set[T]` | `Seq T Int T -- Seq T`; for `xs i v`, `xs` with element `i` replaced by `v`, the length unchanged. A negative index, or one at or past the length, is a `primitive-fault`. |
| `PRIM seq.slice[T]` | `Seq T Int Int -- Seq T`; for `xs s e`, elements `s` up to but not including `e`. Unless `0 <= s <= e <= length`, a `primitive-fault`. |
| `PRIM seq.concat[T]` | `Seq T Seq T -- Seq T`; the lower operand's elements, then the upper's. |

For a declared type `N`, with `F₀ … Fₙ` the types of the fields of its case `c`:

| Target | Effect |
| --- | --- |
| `PRIM node.make[N,c]` | `F₀ … Fₙ -- @N`; the value of case `c` with these fields. |
| `PRIM node.case[N]` | `@N -- Int`; the index of the value's case. |
| `PRIM node.get[N,c,i]` | `@N -- Fᵢ`; field `i`. A value of another case than `c` is a `primitive-fault`. |
| `PRIM node.put[N,c,i]` | `@N Fᵢ -- @N`; the value with field `i` replaced. A value of another case than `c` is a `primitive-fault`. |

Source has names for these: `prim =` is `eq[Int]`, `prim text.eq` is
`eq[Text]`, and `prim seq-int.empty`, `len`, `at`, `push` and `set` are
`seq.*[Int]`, and `prim seq-bool.*` the same at `Bool`. The others have no
source name yet, nor has a declared type or a sequence type other than `Seq Int`
and `Seq Bool` (`todo.first-class-data`): only a kernel program can use them.

Each I/O primitive takes the `World` from below its arguments and gives it back below its
results, calls the host once and costs 1:

| Source | Target | Effect |
| --- | --- | --- |
| `prim io.read-line` | `PRIM io.read-line` | `World -- World Text Bool`; the next line of standard input with its `\n`, and `true`. A last line without a `\n` is still a line. At the end of input, the empty text and `false`. |
| `prim io.read-all` | `PRIM io.read-all` | `World -- World Text`; all the standard input that is left. |
| `prim io.write-out` | `PRIM io.write-out` | `World Text -- World`; writes the bytes to standard output. |
| `prim io.write-err` | `PRIM io.write-err` | `World Text -- World`; writes the bytes to standard error. |
| `prim io.arg-count` | `PRIM io.arg-count` | `World -- World Int`; the number of the program's arguments, without its own name. A count not below 2^63 is a `primitive-fault`. |
| `prim io.arg` | `PRIM io.arg` | `World Int -- World Text Bool`; the argument at an index from 0, and `true`. A negative index, or one at or past the count, gives the empty text and `false`. |
| `prim io.read-file` | `PRIM io.read-file` | `World Text -- World Text Bool`; the whole contents of the file with this name, and `true`. The empty text and `false` when the name is empty or has a zero byte, or the file does not exist or cannot be read. |
| `prim io.write-file` | `PRIM io.write-file` | `World Text Text -- World Bool`; for a name and contents, replaces the whole file, or creates it, and gives `true`. `false` when the name is not valid or the file cannot be written; no file has then changed, except as "Real host" says of what is not replaced. |

Texts are bytes throughout: nothing is decoded, and `\r` is an ordinary byte.

In a word's type a data type has the spelling it has in a key: `Seq(Int)` for
the source's `Seq Int`, and `@Row` for a declared type. A text is any byte string, whether or not it is UTF-8. Every
primitive of a sequence, of a text or of equality costs 1, at every type: the
cost counts steps, not bytes, so a long `text.concat` costs the same as a short
one, and so does `eq` on two values whatever their size
(`todo.bulk-primitive-cost`). `PUSH_LITERAL` accepts any data value, so
`{ 1 2 3 }` and `"abc"` each compile to one instruction. In the
conformance grammar a text renders as `text:` and its bytes in hexadecimal,
and a sequence, a unit or a node as `data:` and the hexadecimal of its type and
value in the encoding of §7, or as `data:too-large` past 64 MiB, which agrees
with nothing. The kernel treats an out-of-range `at` as a primitive with
no successor (its `faults` flag), so the progress theorem allows a stuck
configuration only at such a primitive, and the VM traps there instead of
returning a default.

The table is total over the frozen atom grammar. A compiler must reject an
unknown atom, unresolved word, or primitive outside `Gamma` before execution;
such rejection is distinct from a VM trap. `CALL_WORD` must not inline a word
in a way that changes hot-redefinition behaviour. `QUOTE` stores the value in
the resulting quotation's immutable capture slot and must not clone a linear
resource.

`COMPOSE` creates code `code1 ; code2` and capture vector `captures1 ++
captures2`. Every `PUSH_CAPTURE i` originating in `code2` is rebased to
`i + len(captures1)`; code1 indices are unchanged. Capture slots are consumed
according to their usage. Duplicating a many quotation gives a second value that
behaves as a separate copy, with captures of its own; an executor may share what
the two capture, since no instruction can tell. Duplicating a linear quotation
traps with `resource-fault`.
These rules make quotation composition and copying independent of pointers.

Instruction decoding and dispatch are deterministic. For a given image,
instruction stream, stack, primitive registry, and fuel, there is at most one
next state. A VM may use threaded dispatch internally, but the instruction
semantics above are the conformance boundary.

## 4. Execution and outcomes

The abstract machine state is:

```text
Machine = (ActiveImageHandle, CallFrames, ValueStack, Host,
           Fuel, Cost, Trace)
CallFrame = (code, instruction_pointer, captures, continuation, word_entry)
continuation ::= Halt | Return(frame) | RestoreDip(saved-slot, frame)
```

`ActiveImageHandle` is an atomic pointer to an immutable image snapshot. At
each step the VM fetches from the current `CallFrame`, checks operands and
stack shape, charges its target cost, then performs its transition. A terminal
result has no remaining frames or code and reports the final stack in
bottom-to-top order. A word call resolves the current active image once and
pushes a frame retaining that immutable `WordEntry`; subsequent word calls
resolve the then-current active handle. Frames are administrative continuation
state, not a language return stack: they cannot be pushed, popped, inspected,
serialised as values, or affect a well-typed result except by implementing the
kernel rewrite. `DIP` uses `RestoreDip` to retain the protected value or
`WorldMarker` while its quotation runs, then restores it in the specified
position. `CALL_WORD` enters with `Return` to its caller; `CALL` and `IF` use
`Return`; the entry program uses `Halt`. All continuation tags and transitions
are fixed by this paragraph.

Tail transfers. A `CALL`, `IF` or `CALL_WORD` that is the last instruction of
its frame's code does not push a frame: the finished frame is replaced by the
target, which keeps the finished frame's continuation. `CALL_WORD` is still
charged its entry; `CALL` and `IF` are charged as usual. A frame whose code
owns linear captures never gives up its frame this way, and a quotation that
owns linear captures is never a tail target, so every linear capture is still
checked when the code that owns it ends. A tail quotation keeps its other
captures. The kernel rewrite is unchanged (the reference
interpreter's `S-CALL`, `S-IF` and `S-WORD` concatenate the body onto an empty
remainder), so costs and stacks agree step for step; only the administrative
frame stack differs, and it no longer grows with tail recursion. A loop
written as a tail-recursive word therefore ends on data or on fuel, never on
the depth bound below.

At terminal state the `World` may be on the reported stack: a program hands it
back there, and it stays in place. Any other linear resource left in the
administrative stack is a `resource-fault`, matching the kernel's conditional
exact-once termination obligation; a non-terminating or fuel-exhausted state
may retain it.

For bounded observations, the VM serialises the complete residual frame stack
(word name, code digest, instruction pointers, capture states) in the trace.
Thus fuel exhaustion is replayable and corresponds to a definite residual
configuration, including the saved value for `DIP`.

The conformance boundary renders that configuration in full. Values and
frames use this grammar, in which braces occur in no other alphabet:

```text
value     ::= int | "true" | "false" | "world" | "bytes:" hex
            | "primitive:" udec ":" hex | "text:" hex | "data:" hex | quotation
quotation ::= "quotation:" ("many" | "linear") ":" hex64 "{" [slot {"," slot}] "}"
slot      ::= value | "consumed"
frames    ::= "-" | frame {";" frame}
frame     ::= word "@" pc ":" hex64 ":" cont "{" [slot {"," slot}] "}"
cont      ::= "halt" | "return" | "restore-dip(" value ")"
```

`hex64` is the lowercase SHA-256 of the canonical code (the quotation's body,
or the frame's code). `restore-dip` carries exactly the one saved value and the
other continuations none; a frame violating that renders `invalid-frame`, which
the executor never produces. The legacy spellings `quotation-many`,
`quotation-linear` and `word@pc` are projections that fix no body, capture or
continuation: a reference stated in them is compared by projecting the target
the same way, and an equal projection is an `unsupported-comparison` verdict,
never agreement, while a differing projection still disagrees. The frozen
fixture row `quote` is asserted as unsupported for exactly this reason. A
single root frame stated as `main@pc` inside the entry body is fully
determined and is lifted to the full form before comparison.

Fuel is an explicit finite execution budget. The VM checks fuel before a step;
when none remains it returns `fuel-exhausted` with the current stack, cursor,
image version, and trace. Fuel exhaustion is not termination and is not proof
of divergence. The differential harness classifies dual equivalent-budget
exhaustion as `bounded-fuel-inconclusive`, never as agreement.

Traps are distinguishable terminal outcomes and include:

```text
malformed-instruction | unknown-word | unknown-primitive |
stack-fault | type-fault | resource-fault | primitive-fault |
fuel-exhausted | patch-fault
```

Malformed target data and invalid instructions are target faults. A well-typed
compiled kernel program must not produce the first three, `stack-fault`,
`type-fault`, `resource-fault`, or `primitive-fault` for a total registry
operation; if it does, the compiler or VM has failed. `resource-fault` is the
target classification for a moved linear capture or value being reused or
discarded. The differential harness may retain a more specific internal
subcode, but its cross-host class is `resource-fault`.
Allocation failure while creating a frame, quotation, capture copy, image, or
trace is also `resource-fault` with subcode `allocation-failure`; the VM must
leave the prior machine or image state unchanged at the failed allocation.
Entering an administrative frame beyond the hosted depth bound
(`MAX_CALL_DEPTH`, 256; tail transfers enter none) is `resource-fault` with subcode
`call-depth-exceeded`: the failing instruction is charged and located, the
entry it never made is not charged, and the residual frames are the callers in
flight. The reference interpreter has no such bound, so a deeper program is a
one-sided trap that disagrees by design; it never counts as agreement.
The VM must not turn a trap into a normal value or silently continue. Trap
payloads contain a stable code, instruction/word location, and relevant image
version, but never host addresses or secrets.

Hosted reference VM scope: allocation-failure semantics apply to
target-visible allocation operations and their rollback boundaries. The hosted
reference implementation treats host allocator operations used for diagnostic
cloning, formatting, and collection growth as infallible trusted
infrastructure, consistent with the VM's trusted-but-unverified TCB position.
A bare-metal or `no_std`-allocator port owns interception and rollback of those
host allocation operations as part of its platform contract.
Fuel does not bound memory: `dup compose` doubles a quotation's code and `dup
prim text.concat` doubles a text, each in two steps, so a run can exhaust host
memory well within its fuel, and the conformance executor then aborts rather than
reporting a trap (`todo.bulk-primitive-cost`).

## 5. Cost accounting

The target supplies a concrete total table `kappa_vm` for every instruction,
primitive, and administrative word entry. Costs are non-negative integers.
The required v0.1 default is one unit for each listed instruction, one unit
for `CALL_WORD` entry, and the registry-defined `kappa_vm(prim)` for `PRIM`.
`DIP`, `CALL`, `COMPOSE`, `QUOTE`, `PUSH_CAPTURE`, and `IF` have no hidden additional semantic
cost beyond their dispatched instruction and the instructions they run.

The VM charges before transition and emits a breakdown by instruction, word
entry, primitive, and image version. A failed instruction still reports the
charged cost only if it passed decoding and validation; malformed bytes cost
zero. Implementations may expose wall-clock or allocation counters as
diagnostics, but those are not semantic cost.

The compiler records the kernel atom and source location in debug metadata, or
an equivalent sidecar, so the harness can aggregate target instructions back
to kernel atoms. Raw instruction counts need not equal interpreter steps. The
Lean interpreter remains the oracle for compositional `kappa`; target reports
are checked against this concrete table as required by `dec.diffharness-fuzz-strategy`.

## 6. Image format and word replacement

An image is a versioned immutable snapshot containing:

```text
Image {
  format_version: u16,
  image_version: u64,
  gamma_version: u64,
  words: Name -> WordEntry,
  dictionary_digest: Digest,
  image_digest: Digest,
}
WordEntry {
  name: Name,
  erased_word_type: WordType,
  code: Code[],
  body_digest: Digest,
  kernel_evidence_digest: Digest,
  refinement_evidence_digest: Digest,
  generation: u64,
}
```

Names are canonical UTF-8 strings. `erased_word_type` is the kernel's
`WordType`, including usage annotations, and contains no refinements. The
elaborator's public contract `(WordType, Spec)` and its kernel-equality and
refinement evidence are carried in separate evidence digests, not interpreted
by the VM. Code is
immutable after publication; an image is therefore safe to retain for
rollback.

The verified-patch protocol has these hooks, in order:

1. **Prepare:** receive a replacement name, code, exact old/new erased
   `WordType`, replacement `Spec`, and evidence bound to the body digest and
   expected image version.
2. **Verify:** outside the VM, Lean/elaborator checks exact erased
   `WordType` equality, dictionary well-formedness, and behavioural
   subsumption of the replacement `Spec` by the old contract.
3. **Validate:** the VM checks encoding, referenced words/primitives, digest
   binding, and expected image version without executing the new body.
4. **Commit:** atomically publish a new image snapshot in which exactly one
   `Name -> WordEntry` binding changes. New `CALL_WORD` operations resolve the
   new entry; an in-flight call retains the entry it resolved on entry.
5. **Quiesce/reclaim:** old snapshots and code remain alive until no active
   call or retained quotation refers to them, then may be reclaimed.

Hook 2 is delegated entirely to the caller-supplied verifier: the VM has no
receipt format for elaborator evidence and cannot recompute the payloads the
evidence digests name, so a published patched image is exactly as trusted as
that verifier. The observation surfaces state this as
`patch-admission=external-verifier-unauthenticated`.

The active image handle is separate from a machine's retained call frames.
Commit is all-or-nothing. Readers observe either the old or new binding, never
a partially updated entry. If any hook fails, the old image remains active and
the patch returns `patch-fault` with no semantic state change. Rollback
publishes the requested prior snapshot's contents as a new image with a fresh
monotonically increasing `image_version`; it never rewinds the version counter
or mutates an active entry in place. Publication first reserves the new
snapshot and validates allocation and digest work, so allocation failure also
leaves the old handle active. Reclamation is epoch based: an embedding reports
quiescence for calls and retained quotations, and an old snapshot is reclaimed
only after its publication epoch is quiescent. Image and patch APIs expose
image versions so traces identify which definition ran.

This implements the accepted `dec.patch-compatible-word-replacement` boundary.
Effectful replacements are not admitted by v0.1: equal `World` positions prove
linear threading only, and the proposed decision
`dec.gap-firth-runtime-patch-should-effectful-verified-patch-compatibility-use-an`
must be resolved before an effectful observational contract is added.

## 7. Conformance and auditability

The first conformance suite must include one deterministic witness for every
row in the lowering table and interactions covering nested quotations,
`dip`/`call`, `compose` ownership, both `if` branches, recursive word lookup,
the I/O primitives over a scripted world, primitive faults, malformed instructions, traps,
fuel, costs, patch atomicity, in-flight calls, rollback, and reclamation
quiescence. Each witness states the initial image, `Gamma`, stack, program,
fuel, expected terminal/trap outcome, canonical stack, image version, and cost
breakdown.

The landed differential strategy in `dec.diffharness-fuzz-strategy` is the
agreement gate: deterministic seeded Lean generation produces checked kernel
cases, runs the Lean reference interpreter and the compiled Rust VM, and
compares status, residual program, canonical stack, the state of the world
the run left, and classified traps. Both hosts use the same case-local `Gamma`,
dictionary, initial stack, `kappa`, and semantic fuel translation. Dual fuel
exhaustion is inconclusive; a one-sided exhaustion, unexpected trap, or
terminal mismatch fails. Rust conformance and differential failures are VM
defects even though the VM remains in the trusted computing base.

The canonical wire encoding is frozen for v0.1: unsigned integers use
little-endian LEB128; signed `i64` uses zig-zag LEB128; byte strings and
vectors are length-prefixed; maps are sorted by canonical UTF-8 key bytes; and
tags and opcodes use the declaration order in this document starting at zero.
`WordType` is encoded as its canonical UTF-8 grammar form with no whitespace,
and digests are SHA-256 over canonical body or evidence bytes.
`format_version` and `gamma_version` are mandatory in every image and trace.
Boolean is tag 1 followed by byte `0` or `1`; integer and byte tags follow the
value declaration order. Every instruction is its opcode followed by its
canonical operands: names and primitive IDs are length-prefixed strings,
capture indices and `PICK`/`ROLL` depths are unsigned integers, and nested quotation code is a vector
of instructions followed by its capture vector. Capture state is a bitmap of
consumed slots plus canonical slot values. `World` has the dedicated
zero-payload value tag 5, which an image is refused for using. `Data` has tag
6, followed by the value's type and then the value at that type, so no item
repeats a type:

```text
T ::= 0 (Int) | 1 (Bool) | 2 (Unit) | 3 (Text) | 4 T (Seq of T)
    | 5 N (declared; N is a length-prefixed name)

value at Int   a signed integer
value at Bool  byte 0 or 1
value at Unit  byte 0
value at Text  a length-prefixed byte string
value at Seq T a count, then each item at T
value at N     the index of the case, then each field at its declared type
```

A data value whose type is `Int` or
`Bool` is refused, since tags 0 and 1 are their one encoding. Trace records are vectors of
`(cost, image_version, word_name, code_digest, instruction_pointer,
canonical_stack, canonical_frames, outcome)` records. This fixes
cross-implementation identity while leaving Rust's in-memory layout
unconstrained.

An image is `format_version`, `image_version`, `gamma_version`, the types
section, the word vector and the two image digests. The types section is always
there, with a count of 0 when the program declares nothing:

```text
types ::= count { type }
type  ::= name count { case }
case  ::= name count { field }
field ::= name T
```

A name is length-prefixed, and a type's is `N` of the key grammar in section 3,
without the `@`. The types are sorted by the bytes of their names, so an image
has one encoding; the order of the cases and fields is the source's, since keys
name both by index. The decoder refuses a section that breaks a rule of
`dec.declared-data` 1.6 (`DeclarationFault`): types not in order or twice, a
name that no declared type can have, a type with no case, two cases or two
fields of one name, a name of either with a character it may not have, a
name of any of the three longer than 65,536 bytes (`MAX_NAME_BYTES`), a
field whose type nests more than 32 deep, the parentheses in a
declared name counted, or is not declared. Every count is
checked against the bytes that are left before memory is reserved for it. A
patch carries no types: its words are checked against those of the running
image.

For the bootstrap decoder, `body_digest` is SHA-256 of the canonical encoded
`Code[]` vector, including instruction operands, nested quotation code,
capture bitmaps, and capture values. The two evidence digests name evidence
bytes owned by the elaborator and are not carried in this image wire format;
the bootstrap therefore rejects all-zero evidence digests but cannot
recompute or authenticate their external payloads. Full evidence binding is
the responsibility of the verified patch/elaborator boundary. The bootstrap
smoke image uses SHA-256 of the empty evidence payload for both evidence
slots. This is an explicit scope boundary, not a stand-in digest.

`dictionary_digest` is SHA-256 of the canonical word vector, including each
word's name, erased type, canonical code, three word digests, and generation.
`image_digest` is SHA-256 of the canonical tuple
`(format_version,image_version,gamma_version,types,dictionary_digest)`. Both image
digests follow the word vector in the wire format and are checked before an
image is accepted or executed.

The executor implements `DUP` and `DROP` using the encoded value usage. They
succeed only for `many` values and return `resource-fault` for linear values;
the decoder preserves both opcodes as canonical instructions.

The canonical erased `WordType` string grammar is the following compact form;
it contains no whitespace:

```text
WordType ::= "(" [ "forall" RowName { "," RowName } ";" ] Stack "--" Stack ")"
Stack    ::= [ Item { "," Item } ]
Item     ::= RowName | Name ":" ValueType
ValueType ::= ( Name | T ) [ "^many" | "^linear" ]
            | "[" Stack "--" Stack "]" [ "^many" | "^linear" ]
```

`T` is the grammar of a type in a key (section 3), and a declared type it names
must be in the image. An unannotated stack item is a row variable, so a declared
type before `--` needs its usage (`v0:@R^many`), as `--` could go on its name.
Every row variable must occur
in the preceding `forall` binder. `Name` is a non-empty ASCII identifier;
`RowName` is exactly one Unicode scalar (the canonical example is `ρ`), while
`Name` is an ASCII identifier. Commas are required between adjacent stack items. Empty
stacks are written `--` inside the parentheses, namely `(--)`. Refinements and
whitespace are not part of the erased target string. Decoders must reject
unbound rows, malformed delimiters, unknown usage annotations, all Unicode
whitespace, and non-UTF-8 strings. `forall` is a reserved canonical keyword
prefix, so an unbound name cannot begin with `forall`; a binder is recognised
only when its comma-delimited row list ends with `;`.

For this bounded VM decoder, recursive quotation `ValueType` nesting is limited
to 32 levels, with level 32 accepted and level 33 rejected as an invalid word
type. The canonical `Name` lexical form is exactly
`[A-Za-z_][A-Za-z0-9_]*`; names are case-sensitive and all bytes must be ASCII.

The trusted implementation should therefore remain dependency-minimal and
reviewable: bounded LEB128 decoding, explicit bounds checks, no dynamic code
generation, no host I/O outside the host a run is given, and no unsafe code unless a separately
reviewed implementation need is recorded. The system calls for access control
lists, the rename that gives a new file its name only where no file has it,
and `getrlimit` and `setrlimit` for the memory limit of a run,
which Rust's standard library lacks, come from one crate, `rustix`
(`dec.vm-system-calls`, `dec.run-memory-limit`). On macOS the calls that say what a
process holds and what memory is free, and an allocator for `firth-vm` that counts the
bytes and passes every call on, are in a crate of the VM's own, `macos-memory`, which
depends on `libc` (`dec.run-memory-limit-macos`). With glibc on Linux, two settings of the
allocator are changed, and a call that gives free memory back is made, through a second
one, `glibc-memory`, which depends on nothing (`dec.sequence-blocks`). These two have the
only `unsafe` code of the project's in the VM. A build without `std` has no dependency.
The VM may be built `no_std` with an injected allocator and host adapters supplied only at
the embedding layer; the core must not require an operating system. Runtime and emitted artefacts
use the project's MIT/Apache-2.0 dual-licensing posture.

### Surfaced forks for v0.2+

- Choose the canonical effectful patch observation: World relation, event
  trace, or both, by resolving the registered proposed gap.
- Specify the process/FFI boundary.

### Direct runtime ingress bounds

The direct Rust execution and `ImageStore::new` boundaries enforce the same
4096-element image/code/capture-vector and 1 MiB encoded-image limits as the
byte decoder. They measure before canonical hashing. Explicit initial stacks
have a separate 4096-value and 1 MiB canonical value-vector limit, including
nested code, captures and capture bitmaps. Unexecuted helper bodies and input
quotations do not bypass validation. These are admission limits, not a bound
on all later execution, trace storage or host allocations.

Quotation nesting counts each quotation once, whether it appears in code or
as a captured value; depth 32 is admitted and depth 33 refused. Structural
validation visits each quotation body once per pass rather than doubling work
at every nesting level. Capture indices in initial quotations must be valid
even when the program does not call them.

Direct resource refusals use `LengthLimit`, `InstructionLimit` or
`NestingLimit` as applicable and charge no execution cost. The encoded-input
boundary continues to classify a wire payload over 1 MiB as `InputTooLarge`.
Legacy infallible `seal_image`, `body_digest` and `encode_image` helpers remain
unchecked construction/encoding operations, not admission or proof checks;
callers must not give them malformed in-memory quotation state. Their output
is not trusted merely because it has content digests.

### Execution and transport bounds

The hosted executor admits at most `MAX_CALL_DEPTH` (256) administrative
frames, trapping deterministically as described in §4 instead of exhausting
the native stack; the bound is pinned by a test that executes exactly that
depth inside a 2 MiB thread. The `firth.vm-run.v2` adapter and the `run`
command refuse a fuel budget above `MAX_FUEL` (1,000,000; the default budget
is 100,000). The trace is bounded separately from fuel: an execution records
only its first `MAX_TRACE_EVENTS` (4096) events, each of at most 256 frames,
and later steps are executed and charged without an event. It also records no
more once the texts, packed sequences, names, quotations and captures of frames
copied into the events it has are written with more than 64 MiB
(`TraceEvent::copied_bytes`), and `vm-run` refuses that run with
`output-too-large`. Not counted there are the slots of the stack (at most 4096
at the start and two more for each step before the event) and the frames, whose
number the bounds above limit. A trace of many small stack slots can therefore
take several GB before `vm-run` refuses it (`todo.bulk-primitive-cost`). The
reference runner keeps the same prefix, and the gate compares the two prefixes
and labels the result `agreed-prefix`. A `vm-run` request may say `"trace":
false`: then nothing is recorded, the response's `trace` is `null`, `live_frames`,
the number of frames held at the end, stands in place of `frames`, and `stack` is
`null` for a run that ended with `fuel-exhausted` or `call-depth-exceeded`, so
only the other final stacks and the world count towards its size. The target
semantics leaves the stack out in the same way. Both readers stop
one byte past `MAX_INPUT_BYTES` (1 MiB) and classify the buffer as
`InputTooLarge` at zero cost. The caller of `vm-run` may set another limit for
the request, `--max-request <bytes>`, and for the response,
`--max-response <bytes>`, since only it knows what it asks for and what the
machine can hold. `--memory <MiB>` limits the memory of a run on the production executor
("Running a program"). The first two bound the documents: the program in a request keeps the
limits of an image, and a trace keeps `MAX_RESPONSE_BYTES`. Per-step rollback restores the stack and
truncates the append-only trace, cost and frame vectors rather than copying
the whole machine, so a step costs what the stack holds, not the trace so far: each slot,
and the code and captures of each quotation. A text, a sequence and a node are
held by a reference, so their contents are not copied.

A quotation whose capture bitmap has a consumed bit set is refused with
`InvalidCaptureBitmap` by the wire decoder, by direct validation and by the
adapter: only an executing frame consumes a slot and no consumed slot is ever
pushed back as a value. The adapter checks the same envelope on the
`push-quote` operand path as on the value path. The JSON reader
uses no native recursion, so only the size of a document bounds its nesting. A
quotation past 32 levels is refused with `nesting-limit` by the decoder's check
or, from 34 levels, with `depth-limit` as it is read. The types in a request
are sorted by name, as in an image. A response is at most 64 MiB
(`MAX_RESPONSE_BYTES`) unless the caller gives another limit, its names, trace and values together; one that would be
larger is the error `output-too-large`, which is found before the response is
built, since a small value can share its parts so often that writing it out
would exhaust any memory. The Lean runners refuse the same with the same code.
The reader decodes escaped surrogate pairs and refuses lone
or inverted halves; duplicate members are detected in logarithmic time.

Every observation surface carries the same admission label, stated in the
compiler's vocabulary: `admission=structural-digest-recheck`,
`image-evidence=legacy-content-identifiers-not-authenticated-proofs`,
`refinements=not-checked` and `patch-admission=external-verifier-unauthenticated`.
Image checks are structural, the evidence digests name payloads the VM never
sees, and a published patch is exactly as trusted as the caller's verifier (§6).
The label states this; it does not change it.

### Host interface

A run that does I/O is given a host (`Host` in `src/host.rs`): one method for
each I/O primitive, and `finish`, which hands over what the host has buffered.
`execute_world` (conformance) and `execute_production_world` run an entry with
`World` alone on the stack over a host. Every other entry point has none and
refuses an initial `World`, so no I/O primitive passes validation there.

**Order.** An effect cannot be undone, so an I/O primitive runs in a fixed
order: its operands are validated, room for its results is reserved, the host
is called once, and the results are pushed into the reserved room, which
cannot fail. A `stack-fault`, a `type-fault` or an `allocation-failure` of the
I/O instruction itself therefore means that the host was not called for it.
Rolling back an instruction restores the stack and never the outside. So there
is one case where the reported stack is older than an effect: when the
conformance executor rolls an allocation failure inside a called quotation
back to the call, the stack is the one before the call and what the quotation
wrote stays written. `io_ops` (below) tells: it counts the effects before the
failure too.

**Failure.** A host that cannot carry out an effect ends the run with the trap
`host-error`. Its subcode is `output-closed` when nobody reads standard output
any more, `allocation` when the host could not get memory for the bytes, and
`io` otherwise. The instruction is charged, the stack is the one before it,
and the effect may have been carried out in part. The kernel and the reference
have no such outcome: agreement with them is claimed only for a run whose host
does not fail. A file that cannot be read or written is no host error, since
the program is told by its flag.

**Reports.** Both executors count the calls of the host (`io_ops`), which no
rollback lowers.

**Scripted host.** `ScriptedHost` holds the state of a world in memory and
does what `src/interpreter/Firth/World.lean` defines, function by function. The
state has a JSON form, shared with `worldJson` in the reference:

```text
{"stdin": text, "args": [text, ...],
 "files": [{"name": text, "contents": text},
           {"name": text, "contents": text, "writable": false},
           {"name": text, "unreadable": true}],
 "stdout": text, "stderr": text}
```

A `text` is a string when the bytes are UTF-8 and `{"bytes": [...]}` otherwise.
Every member is required but `writable`, which is `true` when left out. A file
has exactly one of `contents` and `"unreadable": true`. `files` is in strictly
increasing bytewise order of its names. Anything else is refused.

**Real host.** `RealHost` is the operating system. It is trusted, and tested
only by examples (`specs/tcb-boundary.toml`, part `rust-vm-real-host`). Where
the reference has no answer, it does this:

- The end of input is final: once the system reports it, nothing is read
  again, so a terminal is not asked again after Ctrl-D.
- On Unix the streams are the descriptors 0, 1 and 2 themselves. One that is
  open in the wrong mode, or that the system refuses to read or write, is a
  `host-error`. **One that was closed before the start is not noticed**: Rust's
  runtime opens the null device in its place before `firth-vm` runs, so
  standard input is at its end, and what is written is lost without a word,
  as if the caller had chosen `/dev/null`. Elsewhere the streams are those of
  Rust's standard library, which hides a missing one in the same way.
- Standard output is buffered. It is written out before the host waits for
  input, before it opens a file to read or write (which can wait for the other
  end of a named pipe), before anything goes to standard error, and by
  `finish`. Failing at that is a `host-error`, whichever primitive it was for.
  Standard error is not buffered.
- `io.read-file` gives `false` for whatever the system refuses to open or read.
  Only running out of memory ends the run.
- `io.write-file` writes the new contents to a temporary file in the same
  directory (`.firth-<process>-<n>.tmp`), gives it the mode of the old file and
  renames it into place, so a failure leaves the old contents and no reader sees
  half of the new ones. A symbolic link is followed; one that leads nowhere
  gives `false`. A file without write permission gives `false`. On Unix a
  temporary file that replaces a file is created with mode 0600 and stays so
  until it has its contents. Then the program looks at the old file again, and
  once more just before the rename. If the old file has changed or gone, the
  write starts again; after ten attempts it gives `false`, so several programs
  that write one file at once can get `false`. Eight that did nothing else, on a
  busy machine with four cores, got it for 6 of 48,000 writes; eight at a time
  that wrote once each got none in 9,600. Whoever the old file was closed to
  before the contents were complete cannot read them through the temporary file.
  Between a look and the system calls that rely on it a moment stays: whoever is
  shut out in it can still have opened the new file, and what is taken away
  between the last look and the rename is given back. A file that is new gets
  the usual mode under the umask, also while it is written, and also where an
  old file was deleted during the write. It takes the name only if no file has
  it by then; otherwise the write starts again and replaces that file, with its
  permissions. Whoever opened the new file before that may have read the
  contents. On Linux the look and the rename are one step, except on a file
  system without `RENAME_NOREPLACE`; there and on other systems a moment stays
  between them. Under a umask that takes the owner's permission away (0222 or
  0444, say), a file the program added cannot be written again, or cannot be
  read; the reference has no such case.
- On Unix the new file gets the old one's group and owner where the system lets
  the program set them, and then its access control list and its mode. If the
  old file has no list, one that the directory gives its new files is removed.
  Whatever would let anybody but the owner do more than before is left out.
  Where the group could not be set, the group and everybody else get only what
  both had; where the owner could not, neither gets more than the old owner had,
  and the file belongs to whoever runs the program, who then has the owner's
  rights. Where a list could not be read, given or removed, or the old file has
  one and its group or owner could not be set, only the owner's rights are kept.
  An owner or group shown as the id for those the system cannot name
  (`/proc/sys/kernel/overflowuid` and `overflowgid`, usually 65534), such as one
  from outside a container, counts as one that could not be set, also where it
  is a real one. Nothing tells the program that a mode was narrowed. The
  set-user-ID and set-group-ID bits stay only on a file whose owner and group
  were those a new file of the program gets. A sticky bit is not kept.
- The lists meant are Linux's POSIX ones (`system.posix_acl_access`). Others,
  which are macOS's, those of other Unix systems, and on Linux those of NFSv4
  and SMB file systems, are neither read, given nor removed: the new file has
  the old mode and the list its directory gives, if any, and not the old file's.
  So whoever only the old list let in loses that, and whoever only it kept out,
  or only the directory's lets in, can gain, on macOS perhaps even at mode 600.
  No such system was tried.
- That replacement has costs. Other hard links to the old file keep the old
  contents. Extended attributes other than the access control list are lost. A
  file that may be written in a directory that may not gives `false`. Nothing is
  forced to the disk (`fsync`), so a crash of the system can lose the new
  contents. A run that is killed can leave its temporary file.
- Two things are written to directly, not replaced, and there `false` may come
  after some of the bytes. One is what is not a regular file: a terminal, a
  device, a named pipe. The other, on Unix, is whatever standard output or
  standard error is open on, by any name (`/dev/stdout`, or the file the
  caller sent the stream to). Those bytes go to the stream, after what the
  program has written to it, and nothing the program or the file had there is
  lost; the file then holds more than the contents given. (A caller who opens
  one file twice for the two streams, without appending, has each overwrite
  the other, as with any program. `2>&1` shares one position.)
- Writing a file that can be written but not read keeps its mode, so it still
  cannot be read. In the reference it can be read afterwards.
- File names and arguments are the system's bytes on Unix. Elsewhere they must
  be UTF-8.
- Two names can stand for one file (`f` and `./f`, a link, another case on
  some systems), and other processes can change files between two calls. In the
  reference two names are two files and nothing else changes them.

### Running a program

`firth-vm exec <image or program file> [--entry <word>] [--fuel <n>] [--memory
<MiB>] [--args-file <path> | -- <argument>...]` runs a program on the production
executor over the real host. The program's arguments are what follows `--`, or
what the file of `--args-file` holds: each argument's bytes and then a zero byte,
at most 16 MiB in all. (Linux passes a process at most 6 MiB.) A file that holds
more, or that does not end in a zero byte, is a usage error. The entry, by default
the one a program file names and `main` for a plain image, must have the type
`World^linear -- World^linear` or `World^linear -- World^linear Int^many` over one
row; the `Int` is the exit status. Without `--fuel` a run has no step limit. Its
other limit is memory: when it starts, `exec` limits its own address space
(`setrlimit`) to 7/8 of the free memory, or keeps the limit it was started with if
that is lower (`dec.run-memory-limit`). On macOS the 7/8 are a limit on the larger
of the footprint of the process and the bytes the VM has allocated, which the VM
measures itself. `--memory` gives a number of MiB, at least 32, in place of the
7/8. It has the same meaning on macOS, and on Linux it is a limit on the pages that
are resident or swapped out. One that the process was started with still holds. The
VM makes this check from time to time and before each large allocation, so a program
is stopped and reported before the number it watches, on macOS the larger of the two,
passes the limit by more than about 5 %. One case is not covered on macOS: a program
that drops many values and keeps a few small ones among them can hold whole pages that
neither number shows. In the worst case measured, a process held 2.9 times the most
that had been counted at any time before, and more rounds would hold more (`dec.run-memory-limit-macos`). Where the system does not say how much is free, or
takes no limit, a run without `--memory` has the frame and value-stack budgets of
`vm-run` instead. Where it does not say what the process holds, `--memory` is
refused (69). `firth-vm free-memory` prints the free memory in bytes, before the eighth
is taken off, for a caller that starts `vm-run` and cannot read it itself, and ends with
69 where the system does not say. The exit status is:

| Status | Meaning |
| --- | --- |
| 0 | The program ended, and returned 0 or no status. |
| 1 to 63 | The status the program returned. |
| 64 | Usage: bad arguments, an argument file that cannot be read, no such entry, or an entry of another type. |
| 65 | The file is not an image or program file this VM accepts. One built for another version of the image format, the primitives or the program file is named so. |
| 69 | A tool failure: an image that cannot be read, a panic in the VM, or an entry that did not leave the stack its type states. |
| 70 | The program trapped, reached a limit, or returned a status outside 0 to 63. |
| 74 | `host-error`, other than a closed standard output (141) and memory (70). |
| 141 | Nobody reads standard output any more (a closed pipe). Nothing is said about it. |

For 64 to 74 one line on standard error says why; for a trap it is `firth:
<code>[/<subcode>] at <word>@<pc>`, and at the memory limit `firth: memory-limit at
<word>@<pc>: `, the usual cause, how much the run could have and how to change
that. A control character in a name is escaped, and so are U+2028 and U+2029.
The line comes after everything the program wrote. The buffered output is
handed over before the status is chosen, and failing to do so gives 141 or 74
whatever else happened; if the run had failed already, 74 has a second line,
with the first failure first. Output is lost in silence only to a stream that
was closed before the start ("Real host"). The other commands (`run`, `vm-run`, `write-replacement`,
`--smoke`) keep 1 for a failure and 2 for usage, and share 69 for a panic or output that could not be
written and 141 for a closed standard output.

### Program file

A program file is what `firth build` writes, so that whoever has it need not
know the entry. It is these bytes, in order:

1. the text `firth program 1` and a newline (U+000A), where 1 is the version of
   this form;
2. the entry's name in the image, in UTF-8, and a newline;
3. an image ("Image format and word replacement"), to the end of the file.

An image starts with the number of its format, so it is never taken for a
program file, nor is a Firth source. Another version is refused before anything
after it is read. The image is decoded and admitted as any image is, at most
1 MiB, and `exec` checks that the entry is one of its words and has the type of
a program. Nothing here ties the code to checked source: the digests in an
image detect damage, not a change by somebody who can compute them, and the
type of a word is not checked against its code. The file holds no date, and
of where it was built only what the names of words and declared types say: that
of a private one has its file's path from the source root
(`dec.private-names`). A root that exports nothing and is no library file keeps
its own names, which have no path. Only `exec` reads program files; `firth-vm
run` takes a plain image.

`firth-vm write-replacement <new-path> <old-path>` writes its standard input to
a new file, which `firth build` then renames over the old one. It makes the file
exclusively, with mode 600, and does everything through that descriptor, so a
file, link or pipe already at the new path is an error (1) and is not opened.
Once the bytes are written it sets the old file's group and owner, where it may,
and then its mode, without set-user-ID, set-group-ID and sticky bits and less
whatever would let anybody but the owner do more than before. An access control
list is kept, or its directory's removed, by the same code and rule as in
`io.write-file` ("Real host"), limits included. Where the group could not be
set, the group and everybody else get only what both had, and where the owner
could not, neither gets more than the old owner had, and the file belongs to
whoever runs the command, who then has the owner's rights. One line on standard
error says when the mode is not the old one. Unix only.

### Production executor

Everything above describes the conformance executor: the oracle the gates
compare with the Lean reference and target semantics, with its trace, frame
reports, per-step rollback, `MAX_CALL_DEPTH` and `MAX_FUEL`. The crate also
has a production executor (`execute_production`, `ProductionProgram`, and
`vm-run` with `"executor": "production"`) over the same decoded image,
`Value` type and primitive registry. It resolves words and primitives to
indices once at load, keeps frames on a heap stack (so recursion depth is not
bounded by the native stack), records no trace, copies no stack per step and
counts cost as numbers. A literal quotation is held by index and a composed
one by its code ranges and captures. Sequences, texts and quotations are
shared by a reference count: `DUP`, `PICK`, a literal and a capture that is
read again take constant time and copy no bytes, so reading an element or the
length of a value the program keeps is constant time too. The items of a
sequence are shared in the same way, each a 16-byte slot, except that integers
take 8 bytes and booleans 1.

A sequence of more than 1,024 integers, 8,192 booleans or 256 other items is a tree of
blocks of that many, with 128 children to a branch, and a last block that is filled by
appends (`chunks.rs`; `dec.sequence-blocks`). Copies share its blocks. So a `set` or a
`push` moves or copies at most one path of the tree and the last block, however long the
sequence is and whether it is shared or not, and an append never moves the whole. A
shorter sequence, and a text of any length, is one block. A primitive that writes to its
first input (`set`, `push`, `concat`) does it in place when the value is held once, and
otherwise copies what it writes to first: such a block whole, or of a longer sequence its
last block and one path. The items are shared in any case. `slice` keeps the blocks inside
the slice, and copies the items of its last one. It copies the slice whole where that
is less than all of a shared value and up to 128 KiB (16,384 integers, 131,072 booleans
or 8,192 other items), and where its first block would hide more places before the slice
than one for each 16 items of it.

What a program lets go of is not freed in the step that lets it go. The step frees a fixed
number of its parts and lists the rest, and later steps free that. A text is one part. In a
build for Linux with glibc 256 KiB of a long one go at a time. In any other, that for macOS
too, one step frees all of it, in time that grows with its size. The build decides, not the
allocator that a host puts in the place of glibc's: with one that leaves a block where it
is when it is made shorter, a text still goes in pieces, and with one that moves it, what
is left goes at once. If there is no memory for the list, the step frees a long text or a
long sequence of numbers at once too, in time that grows with its size, and what may be
nested is not freed at all. Each later step that allocates frees at least as many bytes as
it takes, before it takes them, and while anything waits the run also frees some after
every 1,024 steps (`garbage.rs`). So a step on one element takes no time that grows with a
sequence, but for one that frees a long text at once, one that finds no memory for the
list, and one at which a check of the memory is due and finds too little: that one frees
all that waits, if it must, and has the allocator give back what is free, which takes time
with the size of both. With glibc the time of a step that frees also grows with the number
of different sizes that the free blocks of the process have (`dec.sequence-blocks`, "What
glibc does"). What a program holds and what waits are together no more than what it held at
one time and 3 KiB. All is freed before a run ends for want of memory. A copied text,
`text.concat`, a bulk `seq.concat`, `eq` and the other primitives that go through a value
still take time with its size, and so do the growth of the value stack and of the frames,
which double, and the freeing at the end of a run (`todo.step-time-outside-sequences`).
Without `std` everything is freed at once.

`eq` reads both values whole unless they are one shared value. A capture read for the last time is moved out
of a quotation held once, and `IF` lets go of the branch it does not run
before it enters the other, so a value that both branches capture is held once
by the one that runs. The integer, comparison and Boolean primitives,
`eq[Int]`, `text.len`, `text.at`, `seq.len`, `seq.at`, `node.case` and
`node.get`, and `seq.set` and `seq.push` where nothing has to be allocated or
copied, have a fast path that does not call their handler
(`production_fast.rs`). It is used only when the registry has the default
handler and a cost of one, and only for operands on which the primitive does
not fault; any other operand goes to the handler, which reports the fault.
A value that `seq.at` or `node.get` reads out is checked against the result type
of the primitive in both cases. Nothing a run reports depends on any of this.
Its limits are options, not constants: a
step limit (default: none), a frame budget (default
`DEFAULT_PRODUCTION_MAX_FRAMES`, 2^20 frames, the running one included) and a
value-stack budget (default `DEFAULT_PRODUCTION_MAX_STACK`, 2^22 values,
counting values set aside by `dip`). Reaching one is a reported stop with its
own status (`step-limit`, `frame-limit` or `stack-limit`) and the stack before
the instruction that would have passed it, not a trap. The default stack
budget is 64 MiB of slots at its final size; a run measured to the
`stack-limit` stop at 4,194,304 values peaked at about 68 MB resident, and at
about 360 MB when the report writes the final stack out.

A report keeps nodes, and sequences of items other than integers and booleans,
shared as the run did. It writes out each copy of a text and of a sequence of
integers or booleans, so a stack of many copies of one can need far more memory
in the report than in the run. A `vm-run` response is at most 64 MiB
(`output-too-large`). `eq` compares a pair of shared parts once, however often
two values hold it. `firth-vm exec` reads the
stack only of a run that completes, and asks for no other
(`execute_production_program`).

Memory is limited by the process that runs the executor, as `firth-vm exec` limits
its own, or by `--memory`. A run that has no more ends with
`resource-fault/allocation-failure` and an empty stack in its report.
`src/runtime/vm/src/memory.rs` says how it stays clear of the allocations that
cannot fail and end the process: every one whose size the program chooses can fail
and is counted, and after 32,768 steps or 7 MiB counted the run checks that 16 MiB
can still be had. Where real memory is limited, that check reads what the process
holds, a growth to 1 MiB or more is checked before it is made, and a write of more
than 256 bytes into room that was there already is counted, and must fit first if it
has 1 MiB or more. The blocks of a long sequence are made by calls that cannot fail, so
an operation counts all that it will make first, and where a check is due asks for that
much too. A check that finds too little frees all that waits and gives free memory back
to the system before it ends the run.

With glibc `firth-vm` has the allocator keep the memory that the process frees while a
program runs, but for blocks of 32 MiB or more (512 KiB where a pointer has 32 bits, the
most that glibc takes there): giving it back takes time in the step that happens to do
it. That is a choice for new blocks, not a promise: glibc may put a block of 32 MiB or
more in a place that is free already, and then keeps it too. So a process may hold more than its program does then, at most
what the program held before, until the run ends or a check finds too little
(`dec.sequence-blocks`). Without `std` there is
no such check, and a small allocation can end the process. Loading an image is not
covered: a process that has too little for it is aborted. One that has less than
about 20 MiB beside it ends its run at the first instruction, as above.

These limits do not bound everything. A report that writes its stack out
(`vm-run`, `execute_production`) can still exhaust memory after the run has
ended, which ends the process. `dup` of a 100,000-element sequence in a loop
reaches `stack-limit` at about 72 MB resident (measured through
`execute_production_program`), but the stack it stops with is 3.4 TB written
out.

How deep values nest does not matter to either executor. Nothing that builds,
shares, compares, writes out or drops a quotation goes into its captures by
native recursion, and `tests/deep_quotations.rs` does all of it at 300,000 deep on
128 KiB of native stack. Quotations in code, and in an initial stack, are
walked by recursion, at most `MAX_NESTING` deep.

The memory of a report is open in `meta/todos/todo.vm-production-executor.md`.

For a run that reaches none of either executor's own bounds (the
conformance executor's `MAX_CALL_DEPTH` and `MAX_FUEL`, the production
executor's frame and stack budgets) and no allocation failure, its observable
results are the conformance executor's: the same final stack,
the same trap code and subcode with the stack the conformance executor
reports at that fault, the same step, target and kernel cost, and the same
calls of the host in the same order; a conformance run that exhausts its fuel stops at the same
point under an equal step limit. Instead of copying the stack, each
instruction is validated before it changes anything. A primitive's inputs are
kept for undo, which is a reference count each, unless that count alone would
make a handler copy what it writes to: a default primitive that writes to a
value held once is guarded instead (an index outside the sequence is found,
and memory made sure of for a push or for what a write copies, before the
handler takes its inputs). `text.at`
has the index guard, `slice` a range guard
(`0 <= start <= end <= length`), `concat` reserves room for the upper
value in the lower one, and the length primitives and `text.lt` cannot
fail. `eq` can fail for want of memory, before it takes its operands. It reports no frames and no trace, and a trap
found when a frame or the run ends (an unconsumed linear capture or a linear
value left on the stack) carries no location. An allocation failure is
reported as `resource-fault`/`allocation-failure`, with the stack before the
instruction where the caller asks for one, for every allocation whose size a program
chooses. Writing out the report, and loading the image, abort the process on
exhaustion, as above, and the conformance executor's rollback of an allocation failure
inside a tail chain to the transferring instruction is not reproduced.

`vm-run` runs a program over a scripted world when the request has the
optional member `world`, the state it starts from. `initial_stack` must then
be empty, and the entry starts with the `World` alone. Both executors take it.
The adapter is `firth.vm-run.v2`: up to `v1` the member did not exist and
`world_observation` was `{"bytes": [...]}`.

`vm-run` selects the production executor with an optional request member
`executor`. Absent, or `"conformance"`, the request is the
`firth.vm-execution.v1` request above, `fuel` required, and the response is
the `firth.observation.v1` response, unchanged. With `"executor":
"production"` the request carries no `fuel` (a `fuel` member is refused with
`invalid-request`), nor `trace`, and may carry `limits`, an object with any of `steps`,
`frames` and `stack`, each a non-negative integer; an absent member keeps the
default above (no step limit). A production request without
`limits.steps` therefore has no bound on run time: a program that does not
terminate never returns, so the caller passes a step limit or enforces its
own timeout. `limits` without `"executor": "production"`,
an unknown member of `limits` and an unknown executor are refused with
`invalid-request`. The production response is its own document, not a
`firth.observation.v1` observation, with these members in this order:

- `request_id`, echoed;
- `executor`: `"production"`;
- `status`: `"success"`, `"trap"` or `"limit"`;
- `stack`: the final stack, or the stack before the faulting or stopping
  instruction, in the observation's value grammar;
- `cost`: `steps`, `total` and `kernel`, as in an observation;
- `trap` and `trap_subcode`: the conformance executor's trap code and
  subcode for a trap, otherwise `null`;
- `location`: for a trap with a faulting instruction, `word`, `pc` and
  `image_version` of that instruction (the top frame the conformance
  response's `frames` reports), otherwise `null`. The production executor
  keeps no saved stacks or capture slots per frame, so it reports this
  location rather than a `frames` array, which would have to leave those
  members out;
- `fault_kernel_cost`: for a trap, the part of `cost.kernel` that the faulting
  instruction was charged, 0 where it faulted before its charge or where a
  frame or the run ended, otherwise `null`. The reference charges only the steps it
  takes, so its cost is `cost.kernel` less this;
- `limit`: `"step-limit"`, `"frame-limit"` or `"stack-limit"` for a limit,
  otherwise `null`;
- `world_observation`, as in an observation: `{"states": [...]}`, which is
  empty for a request without a world and otherwise holds the one state the
  run left, also when it trapped or was stopped;
- `verification`: the same `firth.vm-verification.v1` label as an
  observation.

`firth test` runs each case on the production executor, the reference, the
conformance executor and the Lean target semantics
(`dec.firth-test-executors`). The first two decide it. The other two must agree
with each other always, and with the production executor unless they stopped at
`MAX_CALL_DEPTH` frames or `MAX_FUEL` steps: the response must show that many
(`live_frames`; `cost.steps`), and the
production executor must have gone at least as far.

The production executor is trusted and tested against the conformance
executor, not proved (`specs/tcb-boundary.toml`, part
`rust-vm-production-executor`): every unit test that runs an image through
`execute_diagnostic_entry` or `execute_report_entry` compares the two, a
corpus of whole programs and a seeded generator of structured programs
compare them in the crate's tests, and
`tools/loop/check_vm_executor_agreement.py` compares them on every case of
`examples/programs/cases.json` and `examples/mvp/*.tests.json`, the MVP
applications and the other `examples/mvp` programs, the S5 protocol handler,
and the 30 of the inventory acceptance corpus's 53 cases that reach Firth
(through the allocator and through the policy-change client of each case's
policy; the other 23 are answered by the host alone and run on neither
executor), and checks the production result against each case's written
expected one.
No theorem is about it.
