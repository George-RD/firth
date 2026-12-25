# Compiler admission and evidence

The compiler checks the complete kernel dictionary before returning a target
program. It uses the same Lean stack-effect and ownership checker and primitive
signatures as the source elaborator. This includes unused helpers, callee
signatures, row variables, nested quotations and linear values. A caller cannot
skip this by setting `checking_state: "checked"` or `proof_state: "available"`.
Those fields are historical compatibility assertions, not proof objects. A
refusal here is `firth.compile.typecheck-failed`.

It then types every word a second time, by the rules of the kernel's typing
judgement, with a checker of their own (`dec.kernel-checked-elaboration`). That
checker is proved sound, so there is a theorem about every image that
`Lowering.compileWords` makes: the words it was made from are well typed in the
kernel at the types they declare, whatever the first checker says
(`compileWords_wellTyped` in `src/compiler/Firth/LoweringFacts.lean`). Preservation and
progress then apply to a run of them in the reference semantics
(`compileWords_run_safe`), on the premise that the kernel's rules type the
starting stack too ("The starting stack", below). The two checkers are meant to
agree, so this one has two codes of its own, and neither ever passes in
silence:

| Code | Meaning |
| --- | --- |
| `firth.compile.kernel-check-refused` | The kernel's rules do not give the word its declared type, though the first checker accepts it. This is a defect of the toolchain, not of the program. The message has the declared type, the stack found and the one wanted. |
| `firth.compile.kernel-check-gave-up` | The search for the word's typing stopped at its limit of 100,000,000 steps, so the check says nothing of the word. Its types are too large. |

`firth check`, `build` and `run` report both as they do any refusal of the
compiler, with status 65. A case of `firth test` fails on either, unless the case
expects that code.

## The starting stack

The entry word is typed on its starting stack by the kernel's rules too, before any
executor starts: the stack has to be an instance of the input that the word declares
(`KernelTyping.checkEntry`, proved sound). `compileWords_start_safe` in
`LoweringFacts.lean` is type safety for the loop of the reference runner: a compiled
word on a stack that passes ends with a stack of the output it declares, at the same
types for its rows, or at a fault of a primitive declared partial, or when its fuel is
spent. It has no other trap. The VM, which `firth run` uses, is trusted and tested, not
proved.

| Road | The starting stack |
| --- | --- |
| `firth run`, `firth build`, `firth test` | Checked before any executor starts: `run` and `build` check before they compile, `test` after. A wrong one is a usage error, status 64, or an invalid case of `firth test`. |
| `firthReferenceRun` | The request's member `typing` is required. With the entry's name and the `erased_word_types`, the words and the stack are typed by the runner itself, and a wrong one is refused with no run. With `null` nothing is typed, for tests of the rules on programs that have no type. |
| `firth_run.py run`, the MVP gate, `src/diffharness/` | They send `typing`, and run the reference before the VM. |
| `check_vm_executor_agreement.py` | Runs `vm-run` and no reference, so only `validate_initial_stack` looks at the stack. No theorem is about that. |
| `check_trust_boundaries.py` | Runs `vm-run` before the reference, or without it. Its starting stack is always empty. |
| `run_production_bench.py` | Not checked. It gives the VM's executors stacks written in the bench. |
| `firth run <image>` | Always the World alone. The VM checks that the image gives its entry the type of a program, and nothing checks that the image came from checked source. |
| `vm-run`, `firthTargetRun` | Not checked. They get an image, whose words have no kernel types. `firth run`, `firth test` and the tools that run the reference first check before they call them. |

A signature with no row takes exactly the values it declares: the commands and the
Python tools refuse more, where the kernel would let them lie below.

## Source-backed execution

The source runner, MVP gate and differential driver include an optional
`source` object in their existing compile request:

```json
{
  "source_path": "example.firth",
  "source_text": ": main ( -- n:Int^many ) 42 ;",
  "language_version": "0.1"
}
```

The object is the value of the top-level `source` member, alongside the
existing request ID, selected entry, checked words, erased types and versions.
The compiler re-elaborates these exact bytes and compares every word body and
type with the supplied dictionary. Missing/extra words, changed helpers,
changed bodies and changed types are refused without a target program. Source
paths are diagnostic labels and are never opened by this check. Word order is
not an identity requirement; all names, bodies and types must match.

A coherent new source and its matching kernel can compile. This establishes
correspondence to the submitted source, not an immutable history of earlier
source versions or authorship. There is no hidden cache or reusable proof token.

## Direct kernel execution

Direct structured-kernel requests remain supported and are fully rechecked for
types and ownership, but have no source-origin claim. This supports quotation
boundary types not yet expressible in the source syntax. Omitting the `source`
member selects that narrower mode; a malformed or mismatched source member
never falls back to it.

Successful responses include `verification` with schema
`firth.compiler-verification.v1`, method `kernel-type-and-linearity-recheck`,
`source_bound`, the exact source SHA-256 or null, and current Gamma/target
versions. Both modes state `refinements: "not-checked"` and identify image
evidence as unauthenticated legacy content identifiers.

## Target admission bounds

The VM refuses any image whose code or capture vector holds more than 4096
elements or whose quotations nest deeper than 32 levels
(`src/runtime/vm/src/lib.rs`, `target-spec.md` "Direct runtime ingress
bounds"). The compiler applies the same limits after lowering and reports
`firth.compile.target-bound-exceeded` instead of returning a target program
the VM would refuse to load; a program exactly at either bound compiles.
It also refuses, with the same code, a program of more than 4096 words once
compiled, which one that uses generic words at many types can reach, and one
whose image takes more than 1 MiB (1,048,576 bytes), which is the VM's own
bound on it. A `vm-run` request, which `firth run --entry` and `firth test`
use, is larger than the image: it is JSON, and also holds the entry's name, the
fuel, and the initial stack or the world. `vm-run` reads at most 1 MiB of it unless its caller
gives another limit (`--max-request`), as `firth` does, so there a compiled
program is not refused for the size of its request. The bounds inside a request
stay: those of the image, and at most 4096 values of 1 MiB together in the initial
stack. `firth run` of a program that takes the
`World` hands over the image and has no such request.
A data type is bounded in the same way: the type in a primitive's name nests
at most 32 deep and the type of a literal 33, and the compiler reports
`firth.compile.type-too-deep` past either, for a request as for a program
lowered directly.
A program that declares types carries them in the request's optional member
`types`, and the compiler refuses a set that breaks a rule of
`dec.declared-data`, and a key, a literal or a word type that names a type the
set does not have. It writes the set to the image sorted by name. With a bound
source the member must be what the source declares.
A value of a recursive type can nest deeper than its type: a literal nests at
most 100,000 levels, a sequence counting one and a value of a declared type two,
and the compiler reports `firth.compile.target-bound-exceeded` past that.
Every runner refuses a starting value past the same bound. A quotation nested
beyond 32 levels is refused by the `vm-run` adapter, with `nesting-limit` or,
from 34 levels, `depth-limit`. That limit belongs to the VM and is not enforced
by the compiler.

## What is not proved

Type checking does not discharge application contracts, prove termination,
prove compiler correctness, authenticate an arbitrary target image, or bind
runtime input values to their declared types. Source refinements remain
explicitly unsupported and are refused by source elaboration.

The target v1 fields `kernel_evidence_digest` and
`refinement_evidence_digest` retain their wire names for compatibility. In this
compiler they hash canonical code and erased type respectively. They are
content identifiers, not Lean proofs, solver evidence or authorisation tokens.
The VM bootstrap loader cannot authenticate the compiler invocation from those
bytes, and it now says so on every observation surface: `firth.vm-run.v2`
responses carry a `verification` member with schema
`firth.vm-verification.v1` stating `admission: structural-digest-recheck`,
`image_evidence: legacy-content-identifiers-not-authenticated-proofs`,
`refinements: not-checked` and
`patch_admission: external-verifier-unauthenticated`, the same vocabulary as
this compiler's `verification` member, and `firth-vm run` prints the same
label. Do not accept an untrusted image merely because its hashes are nonzero
or self-consistent. Authenticated image and verified-patch admission remain
separately tracked (`patch-refinement-evidence-admission`) and are not part
of baseline acceptance.

The trusted checking path here includes the Lean runtime, source elaborator,
algorithmic stack/ownership checker, compiler and their shared encoders. The
kernel metatheory is separate evidence: it is not a compiler-correctness proof
or a theorem that these executable implementations contain no defects.

## Verification

`python3 tools/loop/check_compiler_admission.py` builds the real adapters and
runs the public-input corpus. The suite includes forged marker attacks and
same-type source/body substitution, which a type-only check cannot detect.
`--baseline` is an explicit reproduction mode for recording the old bug; it is
never used by the acceptance gate. Full CI also retains the unchanged seeded
source campaign, the original fixed MVP applications and proof-binding checks.
