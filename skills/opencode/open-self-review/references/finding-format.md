# Finding format (self-review presentation)

Field meanings — severity, category, **certainty**, impact — live in the shared
`~/.config/opencode/skills/open-self-review/references/review/finding-taxonomy.md`. This file owns only the **presentation
shape** for self-review.

You already have full context on this branch — you wrote it, or worked through it with
the user this session. These findings are a **note to self**, not a PR comment to an
unfamiliar reviewer: keep the rigor (quote real code, confirm the line with
`~/.config/opencode/skills/open-self-review/bin/confirm-line.sh` — that's what prevents hallucination), drop the
persuasion (no obligation to spell out context you already share). Every finding uses
this shape:

```
file: <repo-relative/path> line <n>
[OpenCode · F<k>] · <Severity> · <category> · certainty <0-100> · impact <low|medium|high>

<the claim, the proof, and why it matters — one flowing paragraph, not sectioned.>

Fix: <the concrete change that resolves it — one sentence or a small snippet.>
```

Two worked examples (match this style and density):

```
file: apps/api/src/dao/repository/mcp-oauth-client.repository.ts line 20
[OpenCode · F2] · Important · bug · certainty 85 · impact medium

DCR client row is shared across users via last-write-wins upsert, no register-once guard — concurrent first-connect race, loser gets invalid_grant, can't self-heal (SDK's token-only invalidate retry doesn't touch the client row).

Fix: ON CONFLICT DO NOTHING + re-read the winning row, or a per-catalog lock around discover+register+save.
```

```
file: apps/api/src/tools/mcp/installed/user-installed-mcp.service.ts line 272
[OpenCode · F1] · Important · performance · certainty 88 · impact medium

revokeBestEffort is awaited before the DB delete/response — blocks disconnect up to ~15s (3 sequential fetches, 5s cap each, no overall budget).

Fix: shared timeout budget across all fetches, or delete row + return first and fire the revoke off the response path.
```

## Certainty & the question stance

`certainty` is a `0-100` score **assigned by the Step-5 verifier**, blind to any
threshold (see the shared `verification.md`). Even on your own branch, the separate
full-context verifier gives an honest "is this really real?" number that your
in-the-moment confidence as the author shouldn't pre-empt.

A finding whose final certainty is **below 60** is rendered as a **question** rather than
an assertion — "worth a look: can `X` actually happen here? if so …" — per the shared
`voice.md`. Keep the evidence; just soften the stance so you sanity-check it rather than
treating a shaky hunch as fact.

## Rules

- One finding per issue. No bundling unrelated problems into one entry.
- The claim must quote code that actually exists in the diff or working tree — never
  paraphrase from memory. This is what the verification pass (Step 5) checks; rigor
  doesn't shrink just because the format got terser.
- `clarification` items are legitimate findings and get their own numbers.
- One paragraph, no section headers. If you need more than a paragraph, that's a sign it
  should be two findings, not one long one.
