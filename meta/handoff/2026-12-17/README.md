# Coordinator handoff, 17 December 2026

Working notes from the coordinating session
(https://claude.ai/code/session_01WyVb4QdvyBkAceWXyZxT9K), kept on this
branch so they survive the session's container. They are not merged and
are not part of the language. Work paused at the maintainer's request at
about 04:00 UTC.

- `design/`: the checked M4 design syntheses. `data.md` covers first-class
  data (PR-4/PR-5 and data declarations). `world.md` covers World I/O (W1
  onwards). `elab.md` covers elaborator types: A1 is PR #273, then A2, B1,
  B2, C1 and C2. `coordinator-answers.md` holds the coordinator's settled
  answers to their open questions, after a skeptic pass.
- `briefs/`: implementer briefs still in use:
  - `int64.md`: work order section 7, on branch
    `claude/checked-int64-reference` with no PR yet;
  - `s1-met.md`: S1, which became PR #274 and the S1 Met PR that follows it;
  - `a1-type-trees.md`: PR #273.
- `review/review-pr.js`: the Workflow script used for independent PR review.
  It runs one reviewer per diff slice, a cross-cutting reviewer and a
  batched adversarial verifier. Its args are pr, head, base, title,
  context, buildWorktree, scratch, slices[{key, model, paths, focus}] and
  cross{model, focus}.

State of each open line is in the PR bodies and the latest coordinator
comments on #267, #273 and #274.
