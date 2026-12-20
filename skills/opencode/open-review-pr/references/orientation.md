# PR orientation brief (review-pr)

A short, developer-friendly narrative of **what this PR does and how**, shown to the user
**before the findings** so they can follow the review, suggest better fixes, or veto
findings with real context. It is a *map before the pins* — chat-only, never posted to
the PR (the user may separately ask to post a summary comment).

## When & how to produce it

- Produce it **in parallel with the finder agents** (Step 5): spawn one dedicated
  `general-purpose` agent whose only job is this brief, so it doesn't slow the review. On
  a `tiny` PR the main agent can just write it directly.
- Inputs, in order:
  1. **PR description** (from the Step 2 metadata) — the author's own statement of intent.
  2. **Ticket** — if a `[A-Z]+-\d+` key is in the title/description and non-empty, the
     Jira summary + description via the Atlassian MCP `getJiraIssue`. Best-effort: a fetch
     error or empty ticket is fine — note it and lean on the rest.
  3. **Commit messages** on the branch.
  4. A **quick structural read of the diff** (`pr-{id}.diff` + the clone) — which files
     and modules changed and how they fit together. This is a skim for shape, not the
     line-by-line review the finders do.

## Output shape (keep it scannable — a short brief, not an essay)

**What & why** — 1–2 sentences: the problem/goal and the intended outcome.

**How** — the approach in plain terms: the key files/modules and the role each plays, the
main code path(s) the change flows through, and any notable data/contract/schema changes.

**Worth knowing** — anything surprising or risky at a glance, and — importantly — where
the **code appears to diverge from the stated intent** (a natural tie-in to
ticket-alignment). If the PR description and ticket were both thin/empty, say so here so
the reader knows the brief leans on the code itself.

## Sourcing discipline

- **Ground every claim in the diff.** Don't invent intent or narrate what you assume the
  author meant — if the description/ticket don't say and the code doesn't show it, say
  it's unclear.
- The brief is **orientation, not judgment**: it doesn't rank or score anything and it
  isn't a finding. Real problems still come out through the normal finder → verify →
  triage pipeline.
- Present it at the **top of Step 7**, above the numbered findings, clearly labeled as
  context for the chat only.
