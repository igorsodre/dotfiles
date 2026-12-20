# Finding format (review-pr presentation)

Field meanings — severity, category, **certainty**, impact — live in the shared
`~/.config/opencode/skills/open-review-pr/references/review/finding-taxonomy.md`. This file owns only the **presentation
shape** for a finding that may be posted as a PR comment to an author who lacks your
context, so it carries its evidence with it.

Every finding — whether produced by a review agent or presented to the user — uses this
shape:

```
file: <repo-relative/path> line <n>
[OpenCode · F<k>] · <Severity> · <category> · certainty <0-100> · impact <low|medium|high>

<one-sentence summary of the defect/observation, in a natural reviewer voice>

Evidence

<the smallest code excerpt that proves it, plus the reasoning that connects the
excerpt to the claim. Cite concrete inputs/state → wrong output/behavior. If a
library/API claim is involved, name the package@version and what was verified.>

Suggested fix

<the concrete change that resolves it — one or two sentences or a small snippet, offered
as advice, not an order.>
```

Two worked examples (match this style and density):

```
file: apps/api/src/dao/repository/mcp-oauth-client.repository.ts line 20
[OpenCode · F2] · Important · bug · certainty 85 · impact medium

Two people connecting the same never-registered MCP server at once can knock each other out — the client row is shared and overwritten last-write-wins, with no register-once guard.

Evidence

await this.repository.upsert({ mcpCatalogId, clientInfo }, ['mcpCatalogId']); — both concurrent users run DCR (distinct client_id each), the second overwrites the first; the callback re-reads the overwritten client_id for the token exchange → the losing user gets invalid_grant. Verified against @ai-sdk/mcp@1.0.42; the SDK's invalidateCredentials('tokens') retry clears only tokens, not the client row, so retry can't heal — only a fresh full connect() does.

Suggested fix

Make first registration atomic — ON CONFLICT DO NOTHING then re-read the winning row, or a short per-catalog lock around discover+register+save — so all concurrent first-connects converge on one client_id.
```

```
file: apps/api/src/tools/mcp/installed/user-installed-mcp.service.ts line 272
[OpenCode · F1] · Important · performance · certainty 88 · impact medium

Disconnect hangs for up to ~15s because best-effort OAuth revocation is awaited before the row is deleted and the response returns.

Evidence

await this.revocation.revokeBestEffort(scope.userId, mcpCatalogId, catalog.url); — up to three sequential fetches, each capped only per-hop at AbortSignal.timeout(5000), no overall budget, discovery not cached.

Suggested fix

Cap the total revocation budget with one shared AbortSignal/Promise.race, or read tokens → delete row → return, and fire the revoke off the response path.
```

## Certainty, voice, and the question stance

- `certainty` is `0-100`, **assigned by the Step-6.5 verifier**, blind to the posting
  threshold (see the shared `verification.md`). Review agents leave it empty.
- Write the summary and evidence in a **natural, collegial reviewer voice** — advisory,
  not robotic — per `~/.config/opencode/skills/open-review-pr/references/review/voice.md`. Vary openers; label the fix
  "Suggested," never a command.
- A finding with **`certainty < 60` is rendered as a question** to the author ("Quick
  check — can `X` happen here? If so …") rather than an assertion. Same evidence, humbler
  stance; the author has context you don't.

## Rules

- One finding per issue. No bundling unrelated problems into one entry.
- Evidence must quote code that actually exists in the diff or clone — never paraphrase
  from memory. This is what the verification pass (Step 7) checks.
- `clarification` items are legitimate findings and get their own numbers.
- Keep summaries to one sentence; put detail in Evidence.
