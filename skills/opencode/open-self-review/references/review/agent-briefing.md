# Agent briefing (shared)

What every review agent is told, in `review-pr` and `self-review` alike. Each skill
supplies its own **review root** and **verifier step**, then hands the agent this file.

Instruct every agent to:

- **Use the review root for full context** — read whole files, not just the diff hunks.
- **Skip** generated/vendored/lock files, per the checklist's hard-skips.
- **Trace callers/consumers of any changed exported function, interface, or API contract.**
  `grep` the **full repo** — not just the diff — for existing usages and check whether they
  still hold. A changed contract breaking a distant, unchanged caller is exactly the bug
  class a diff-only reading misses, and nobody else has reviewed this code either.
- **Write and run probe scripts to prove a suspected finding reproduces** — heavily
  encouraged, rather than theorising — and **search the web** to verify any library/API
  claim. Probe discipline and guardrails: `references/probing.md`.
- **Leave `certainty` empty.** The verifier assigns it blind; a number filled in here
  anchors the verifier to the finder's confidence.
- **Return an empty result when the code is fine.** That is the correct and common answer —
  do not pad.
- **Return findings only** in the finding format the skill supplied.

## What the calling skill adds

Each skill states these itself, because they genuinely differ:

- **Review root** — a `/tmp` clone (`review-pr`) or the real working tree (`self-review`).
- **Verifier step** — which step assigns certainty, named so the instruction above resolves.
- **Intent spec** — the PR description is the primary, authoritative scope statement in
  `review-pr`; `self-review` has commit messages and an optional ticket instead.
