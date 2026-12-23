---
node: firth.toolchain.agent
status: done
created: 2026-12-15
---

# `firth.elaboration.unsupported-literal` has no message or hint

Done 22 December 2026: every form of literal now has a value (`literalAtom`,
`src/elaborator/Firth/Erasure.lean`), so no program gets this refusal. The
report as it was filed:

Found while building `firth check` (`todo.firth-command`). The envelope for
an unsupported literal (`src/agent/Firth/Agent/ElaboratorDiagnostics.lean`,
the `.unsupportedLiteral` case of the erasure diagnostics) has empty
`message_params`, so it carries no plain-language message and no hint,
unlike the other elaboration diagnostics. `firth check
examples/programs/refused/text-literal.firth` (and `char-literal.firth`)
therefore prints the message key, `diagnostic.unsupported_literal`, where a
sentence should be.

To close: the diagnostic says which literal is not supported and what to
write instead, with a test of its text. The text-values work may remove this
refusal for text literals; the character literal and any remaining case
still need the message.
