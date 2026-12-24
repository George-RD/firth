---
node: firth.toolchain.diffharness
status: open
created: 2026-12-15
---

## Goal

The differential harness (`src/diffharness/harness.py`) generates programs
over integers, Booleans and `unit` only. Its oracle threads one integer through each
fragment, so it generates no `Seq Int`, `Seq Bool` or `Text` value, and no
text or sequence primitive is ever run on generated inputs. It declares no
record or variant either, so no `match`, field or `prim =` on one is.

The campaign over worlds (`src/diffharness/worlds.py`) does run text primitives on
generated texts, against an oracle of its own. The only sequences in its programs are
bytes on their way to or from a text and `{ unit }`. It declares no type.

The VM's seeded production-executor fuzzer (`tests_production_fuzz.rs`) does
generate texts and sequences, and rejects the planted `UnguardedText` defect.
It runs `.at`, `.slice`, `.concat`, `.lt`, `.to-bytes` and `.from-bytes` on
texts, with indices and ranges that fault. It does not run `.len` or `.eq`, a
slice other than 1 to 2, a `.from-bytes` that faults, or bytes above 127. It
compares the two executors and has no oracle of its own.

## Acceptance criteria

- The generator produces fragments that use each of the eight text
  primitives (`text.len`, `.at`, `.slice`, `.concat`, `.eq`, `.lt`,
  `.to-bytes`, `.from-bytes`) and each sequence primitive (`seq-int.empty`,
  `.len`, `.at`, `.push`, `.set`, and the same for `seq-bool`), with inputs
  that reach each primitive fault (a text or sequence index outside the
  value, a slice range out of order or past the end, a byte outside 0 to 255)
  and bytes above 127.
- The VM's seeded production-executor fuzzer (`tests_production_fuzz.rs`)
  generates `Text` values and runs each text primitive on them, including
  the inputs that fault, and rejects the planted `UnguardedText` defect,
  which is then no longer excluded from its planted-defect test. (The defect
  is rejected. The primitives and inputs named above are still missing.)
- The oracle states each fragment's result from the documented meaning of
  the primitives, not from either host, and planted shared bugs (an
  off-by-one slice, a signed byte order, a wrapping `text.from-bytes`) are
  shown to be caught, as the existing integer planted bugs are.

- The generator declares records and variants, a recursive one among them, and
  produces fragments that make, take apart, change and compare their values and hold
  them in sequences. A planted shared bug (a wrong field, two arms of a `match`
  exchanged) is caught.

## Traceability

Found by the text-values PR (`todo.text-values`): extending the generator was
not a contained change, because its case model and oracle are built around
one integer value per fragment.
