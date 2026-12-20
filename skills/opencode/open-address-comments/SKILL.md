---
name: open-address-comments
description: Addresses the review comments on your PR - filters out hallucinated ones, fixes the real ones, drafts replies you pick before posting. Takes a PR URL that must match your current branch.
compatibility: opencode
metadata:
  category: quality
  scope: current-working-branch-pr
  workflow: assess-verify-hold-fix-reply
---

# open-address-comments

This skill is self-contained. Load and follow the files under `~/.config/opencode/skills/open-address-comments/references/` at the point
they are needed.

Take the comments on a PR (left by teammates, or by an LLM review a teammate ran and
posted), keep only the ones that are **real and still open**, fix those the best way,
and draft friendly first-person replies you can edit and pick before posting.

**Tone for replies:** brief, friendly, first-person developer (see
`~/.config/opencode/skills/open-address-comments/references/reply-style.md`).

**Verification capability (you and every sub-agent):** build and execute **probe
scripts**, and **search online**, to confirm or refute any suspicion. Probing is
**heavily encouraged** — it's the main guard against acting on a hallucinated comment.
Discipline and guardrails: `~/.config/opencode/skills/open-address-comments/references/probing.md`; the review root is the
user's real working tree, so the non-mutating rule is load-bearing. You have an advantage
the reviewer lacked: the working branch, and the user's original guidance from when the
feature was built.

Work through the steps in order.

---

## Step 1 — Parse URL + branch-match guard (HARD STOP on mismatch)

**Transport:** every `bb_get`/`bb_post` below goes through the Bitbucket MCP first. If the MCP transport
fails (`fetch failed`, a 5xx from the MCP itself, tool unavailable — a legitimate 4xx is *not* a transport
failure), read `~/.config/opencode/skills/open-address-comments/references/bitbucket-fallback.md` and use the `~/.config/opencode/skills/open-address-comments/bin/bb-api.sh` curl
fallback for the rest of the run, escalating to the user only if that fails too. Note the branch-match
guard below is unaffected: a hard stop on mismatch stays a hard stop regardless of transport.

- Parse the PR reference: `~/.config/opencode/skills/open-address-comments/bin/pr-parse.sh '<pr-url>'` → `{workspace, repo, id}`.
- `bb_get /repositories/{ws}/{repo}/pullrequests/{id}` jq:
  `{source_branch: source.branch.name, source_repo: source.repository.full_name, dest_repo: destination.repository.full_name, title: title}`.
- **Guard (HARD STOP):** run the safety gate — it reads the local branch + origin repo,
  compares against the PR (source repo for forks, else dest repo), and **exits non-zero on
  mismatch**:
  ```bash
  ~/.config/opencode/skills/open-address-comments/bin/branch-guard.sh --source-branch {source_branch} \
    --source-repo {source_repo} --dest-repo {dest_repo}
  ```
  If it exits **non-zero**, **STOP immediately** — print its `reason` (expected vs actual)
  and do **not** fetch comments, spawn agents, or touch anything. This protects against
  running the skill against the wrong PR, and a hard stop stays a hard stop regardless of
  transport.

## Step 2 — Fetch comments + filter to still-open ones (one script)

- `bb_get .../pullrequests/{id}/comments` (paginate), preserving the nested shape the
  filter needs (keep `parent`/`user` as objects, don't flatten):
  `values[*].{id, parent, deleted, resolution, inline, content: {raw: content.raw}, user: {uuid: user.uuid, display_name: user.display_name}}`.
  Save the array to the scratchpad as `comments-{id}.json`.
- `bb_get /user` jq `{uuid: uuid}` to learn the current user's identity.
- Filter to the units to address with the shared helper (top-level, non-deleted,
  unresolved, and not already replied-to by you — previous runs and manual handling are
  skipped):
  ```bash
  ~/.config/opencode/skills/open-address-comments/bin/open-comments.sh --me <uuid> < comments-{id}.json   # → {units, skipped}
  ```
  Each `unit` keeps its `id`, `inline` (`path`/`to`/`from`) if present, and `content.raw`
  (which may include a reviewer "Suggested fix"). Report the `skipped` count.
- If `units` is empty, tell the user all comments are already addressed and stop.

Then check for an interrupted run. A long pass killed by an API limit leaves recoverable
work, and recovery only happens if you look for it:

```bash
LEDGER=$(~/.config/opencode/skills/open-address-comments/bin/run-ledger.sh --skill address-comments --target '<pr-url>')
[ -f "$LEDGER" ] && cat "$LEDGER"
```

If it exists, say which step the previous run reached and which agents failed, then offer to
resume. Resume with the `task` tool using the recorded `task_id` — it reuses the session with
full history. **Recording the id at spawn is mandatory here**: opencode's abort path prints
"Tool execution aborted" without a session identifier, and the upstream request to surface it
was closed as not planned, so the manifest is the only place that id survives. Keep every
`returned` agent's output from the ledger's `## Consolidated` section and continue from the
recorded step.


## Step 3 — First-pass assessment (main agent, full build context)

For each open comment, form your own initial judgment — plausibly-real /
likely-hallucination / unclear — using the working tree, **probe scripts**, and web
search. You know how the feature was built; the reviewer LLM didn't. Record reasoning.

## Step 4 — Adversarial "refuting" subagents

Follow `~/.config/opencode/skills/open-address-comments/references/verification.md`. Spawn **fresh** refuter subagents (as many as
warranted; **≥2** for high-stakes) that try to **refute** each comment against the real
code — probing first, bash-confirming the cited line. Verdict per comment: **CONFIRMED**
/ **REFUTED** / **UNCLEAR**. For each CONFIRMED comment that carries a proposed
solution, also tag it **adopt / improve / replace** and record the approach we'll
actually take and why (the issue must be fixed the best way — not blindly the proposal;
watch for fixes that patch one instance when the whole *class* should be fixed).

## Step 5 — Present the assessment

Print a numbered list: each open comment's `file:line` + short quote, its verdict, the
reasoning (with probe/search evidence), and — for CONFIRMED — the chosen fix approach
(noting any divergence from the comment's proposal). Show the skipped-as-addressed count
and the one-line tally.

**Stop here.** Do not switch to plan mode yet — wait for the user's next message. Treat
any reply that isn't a clear go-ahead (a question, a pushback on a verdict, more context)
as feedback on the assessment: fold it in, re-verify if it opens a new thread, adjust the
verdicts if warranted, and re-present. Only when the user clearly signals they're ready —
e.g. "make plan", "let's plan", "ok plan it" — proceed to Step 6.

## Step 6 — Plan the CONFIRMED fixes, then implement them

Once the user has given the go-ahead, switch to plan mode (or equivalent planning
behavior) with a fix plan grouped by
comment. For each: `file:line`, the problem, and **the fix we'll actually apply** (the
chosen approach from Step 4 — not
automatically the comment's proposal); when we diverge from the proposal, say so and why
(simpler / more complete / fixes the broader class). Reuse existing utilities/patterns.
The user reviews/adjusts/approves; after approval, **implement the fixes** (confirm each
edit location with `~/.config/opencode/skills/open-address-comments/bin/confirm-line.sh`). REFUTED/UNCLEAR comments get no code
change.

## Step 7 — Verify each fix actually landed (before drafting any reply)

Don't accept your own fix on faith. For every fix you just implemented, run
`~/.config/opencode/skills/open-address-comments/references/review/verify-the-fix.md` against the **real working tree**:
- If the comment was originally confirmed with a **probe**, re-run that same probe — a
  pass is authoritative.
- Otherwise, locate the code via a resilient anchor (`~/.config/opencode/skills/open-address-comments/bin/confirm-line.sh`) and
  check the described defect is genuinely gone — and, for a class fix, that the sibling
  sites are handled too, not just the one line the reviewer quoted.

Record a verdict per fixed comment:
- `resolved` → the fix holds; only these may be described as "fixed" in Step 8.
- `still-present` → it didn't hold; go back and fix it properly — do **not** draft a
  "fixed" reply.
- `unclear` → note it; the Step 8 reply will honestly say you couldn't fully verify.

## Step 8 — Draft replies (after fixes are verified)

Per `~/.config/opencode/skills/open-address-comments/references/reply-style.md` (and the shared `~/.config/opencode/skills/open-address-comments/references/review/voice.md` —
conversational, advisory, varied openers), draft one reply per open comment, honoring the
Step 7 verdict:
- **CONFIRMED + `resolved`** → "good catch — fixed by <what changed>"; if solved
  differently than proposed, note the approach and why, briefly.
- **CONFIRMED + `unclear`** → say what you changed and that you couldn't fully confirm it
  — don't overclaim "fixed."
- **REFUTED** → friendly explanation of why it doesn't apply, citing the evidence.
- **UNCLEAR** → a short clarification question (this is the low-confidence "ask, don't
  assert" case from `voice.md`).
First-person, brief, friendly, plain text — **no leading `|` on any line**.

## Step 9 — Edit, pick, then post as threaded replies

- Present the drafts **numbered**. Let the user **edit** any draft (they describe the
  change; you revise it) **and then pick** which to post (e.g. "post 1, 3, 4"). Post
  nothing until they choose.
- **Re-resolve right before posting** (per `~/.config/opencode/skills/open-address-comments/references/review/monitor.md`):
  re-fetch the comments immediately before the first post. If the reviewer has replied on
  a thread since Step 2, or resolved one, reconcile — don't post a reply that duplicates
  or talks past what just landed.
- Post each chosen reply as a **threaded reply** on its original comment:
  `bb_post .../pullrequests/{id}/comments` body
  `{ "content": { "raw": "<reply>" }, "parent": { "id": <comment_id> } }`.
- **Fallbacks:** if the threaded reply is rejected, retry as an inline comment on the
  original's anchor (`inline: {path, to}`), then as a general comment; if all fail,
  print the raw reply text so the user can paste it manually. These are **comment-shape**
  fallbacks — orthogonal to the transport fallback: each rung may be served by the MCP or by
  `bb-api.sh`, and a transport switch never posts a reply the user didn't pick.
- Report a per-reply success/fail summary. Never post a reply the user didn't pick;
  never approve/merge/decline the PR.

## Step 10 — Optional: watch for the reviewer's response

After posting, **offer** to keep an eye on the threads you replied on. Only if the user
wants to wait, follow `~/.config/opencode/skills/open-address-comments/references/review/monitor.md`: use
`ScheduleWakeup`/`Monitor` (never chained sleeps) to watch for the reviewer's counter-reply
or new activity, and when one arrives, treat it as a new comment — back through the
assessment + verification flow above — rather than leaving it hanging.
