---
name: open-review-pr
description: Reviews a Bitbucket pull request end-to-end and posts a user-selected subset of findings back as inline comments.
compatibility: opencode
metadata:
  category: quality
  scope: bitbucket-pull-requests
  workflow: review-verify-triage-post
---

# open-review-pr

Perform a thorough, low-bias review of a Bitbucket pull request, then post the
findings the user selects. The input is a Bitbucket PR URL.

**Tone:** be pragmatic. If the PR solves the problem in a good way — even one you
wouldn't have chosen — let it go. Flag things that are wrong, risky, or clearly
worse, not things that are merely different from your preference.

**Verification capability (you and every sub-agent):** you are allowed to build and
execute **probe scripts**, and to **search online**, to confirm or refute any
suspicion. Probing is **heavily encouraged** — it is the single most effective guard
against hallucinated findings. Whenever a finding's soundness can be checked by
running something (reproduce the bug, exercise the edge case, validate a library/API
contract), **run it** rather than reasoning in your head; a finding that could have
been probed but wasn't should carry lower certainty. Probes are disposable and
**non-mutating**: write them to the scratchpad or a `.probe/` dir inside the clone,
never commit/push or change PR/repo state, never call production/external systems with
real credentials, no destructive commands. Cite any probe result or external source in
the finding's Evidence (what was run/read + the observed result / source + version).

Work through the steps below in order. Read the referenced files at the point they
are needed (don't preload everything).

---

## Step 1 — Parse the PR URL

Parse the reference with the shared script (handles both `pull-requests`/`pullrequests`
spellings and a trailing `/diff`, or a bare numeric id):

```bash
~/.config/opencode/skills/open-review-pr/bin/pr-parse.sh '<pr-url-or-id>'   # → {"workspace","repo","id"}
```

Use `{workspace}`, `{repo}`, `{id}` from its JSON for the rest of the run. If it exits
non-zero (a repo/source URL like `.../src/...`, or anything without a PR id), ask the
user for the PR URL and stop.

Then check for an interrupted run. A long pass killed by an API limit leaves recoverable
work, and recovery only happens if you look for it:

```bash
LEDGER=$(~/.config/opencode/skills/open-review-pr/bin/run-ledger.sh --skill review-pr --target '<pr-url>')
[ -f "$LEDGER" ] && cat "$LEDGER"
```

If it exists, say which step the previous run reached and which agents failed, then offer to
resume. Resume with the `task` tool using the recorded `task_id` — it reuses the session with
full history. **Recording the id at spawn is mandatory here**: opencode's abort path prints
"Tool execution aborted" without a session identifier, and the upstream request to surface it
was closed as not planned, so the manifest is the only place that id survives. Keep every
`returned` agent's output from the ledger's `## Consolidated` section and continue from the
recorded step.


All MCP calls below use the Bitbucket MCP (`bb_get` / `bb_post`), with the
`/2.0` prefix added automatically. Always pass a `jq` filter to keep responses cheap.

**If the Bitbucket MCP transport fails** — `fetch failed`, a 5xx from the MCP itself, or the tool being
unavailable; a legitimate 4xx is *not* a transport failure — read
`~/.config/opencode/skills/open-review-pr/references/bitbucket-fallback.md` and switch to the `~/.config/opencode/skills/open-review-pr/bin/bb-api.sh` curl fallback
for the rest of the run, escalating to the user only if that fails too. This covers every
`bb_get`/`bb_post` in this skill and in `references/posting.md`.

## Step 2 — Fetch PR metadata

Use `bb_get`:

1. `GET /repositories/{ws}/{repo}/pullrequests/{id}`
   jq: `{title: title, description: description, source_branch: source.branch.name, dest_branch: destination.branch.name, source_repo: source.repository.full_name, dest_repo: destination.repository.full_name, state: state, author: author.display_name, source_commit: source.commit.hash}`
   - If `source_repo != dest_repo`, this is a **fork** — remember it for Step 4.
   - Keep `source_commit` — it's the baseline Step 10 compares against to detect new
     commits landing later in the review.
2. `GET /repositories/{ws}/{repo}/pullrequests/{id}/diff` — the **authoritative
   changed-line set** (matches what reviewers see). Save it to the scratchpad as
   `pr-{id}.diff`. (No `jq`; this endpoint returns raw diff text.)
3. `GET /repositories/{ws}/{repo}/pullrequests/{id}/comments` (paginate with
   `pagelen`/`page`) jq: `values[*].{id: id, inline: inline, raw: content.raw, deleted: deleted}`.
   Keep non-deleted comments so the review **does not duplicate** existing feedback.
   Retain this list as-is (ids in particular) — it's the baseline Step 10 diffs
   against to spot comments that arrive later, mid-review.
4. **Compute the diff size deterministically — don't sum it mentally.** Summing
   per-file line counts across potentially dozens of entries is exactly the kind of
   aggregation an LLM gets wrong, and this number gates real behavior in Step 5 (agent
   count, whether large-PR mode fires), so a silent miscount matters. Fetch
   `GET /repositories/{ws}/{repo}/pullrequests/{id}/diffstat` with `bb_get`
   (`outputFormat: "json"`, no `jq` transform — paginate and concatenate `values` if
   `next` is present), save the raw JSON to the scratchpad, then compute the totals
   with the real `jq` CLI via `Bash`:
   ```bash
   ~/.config/opencode/skills/open-review-pr/bin/review-scope.sh --diffstat /tmp/pr-{id}-diffstat*.json
   # -> {"lines_changed":N,"files_changed":N,"size_tier":"tiny|normal|large"}
   ```
   Use these two integers as-is (they come from the Bitbucket diffstat — the
   authoritative changed-line set, so keep them, not local-git counts). Derive the
   **size tier** from them with the shared helper, which encodes the tiny/normal/large
   thresholds once (same source of truth as self-review):
   ```bash
   ~/.config/opencode/skills/open-review-pr/bin/review-scope.sh --tier <lines_changed> <files_changed>   # → tiny|normal|large
   ```

## Step 3 — Establish intent (PR description first, Jira as backup)

See `~/.config/opencode/skills/open-review-pr/references/review/review-checklist.md` for the full guardrails. In short, precedence is:
1. **PR description** — the primary, authoritative statement of scope. Often more
   complete and current than the ticket. A PR doing **more** than its ticket is
   expected and is **not** a finding.
2. **Jira ticket** — supplementary. Extract the first `[A-Z]+-\d+` key from the PR
   title/description; if found, fetch via Atlassian MCP `getJiraIssue`
   (jq/fields: summary + description). Best-effort: empty ticket → rely on the PR
   description; fetch error → continue and note Jira was unavailable.
3. If the PR description is empty/thin, fall back to ticket, then infer from the
   diff, and raise a `clarification` finding asking the author to state intent.

## Step 4 — Clone the repo (blobless) into /tmp

```bash
cd /tmp
DIR="review-{repo}-pr{id}"
rm -rf "$DIR"
git clone --filter=blob:none --no-tags \
  git@bitbucket.org:{workspace}/{repo}.git "$DIR"
cd "$DIR"
git fetch --filter=blob:none origin {dest_branch} {source_branch}
git checkout {source_branch}
```

- **Fork PRs:** the source branch is not on `origin`. Add the fork and fetch from it:
  `git remote add fork git@bitbucket.org:{source_repo}.git && git fetch --filter=blob:none fork {source_branch} && git checkout -b {source_branch} fork/{source_branch}`.
- Compare against **freshly-fetched `origin/{dest_branch}`** (never a stale local
  `main`). A useful local diff: `git diff origin/{dest_branch}...HEAD`.
- **Sanity check:** if the local diff and the API diff (`pr-{id}.diff`) disagree
  materially, trust the **API diff** for *which lines changed* and use the clone only
  for surrounding-code context.

## Step 5 — Size the review, then spawn agents

Use the **size tier** from Step 2 (`review-scope.sh --tier`) to size the review before
spawning anyone — don't run the same fixed agent count on every PR regardless of size.

**Size tiers:**
- **`tiny`**: spawn **1** `reviewer` agent. Multiple independent full-checklist
  passes on a 5-line diff reliably manufacture low-value findings just to have something
  to report; one agent plus the Step 8 materiality triage is enough signal at this size.
- **`normal`**: spawn **≥3** `reviewer` agents in parallel (one message, multiple
  `Agent` calls) to remove author bias.
- **`large`** (large-PR mode): see below.

Give **each** agent (all tiers):
- PR title + **full PR description** (the primary intent spec) + Jira context (or "none")
- Path to `pr-{id}.diff` and the clone path `/tmp/review-{repo}-pr{id}`
- The condensed existing-comments list (tell them not to re-raise the **same issue** —
  see `~/.config/opencode/skills/open-review-pr/references/review/review-checklist.md`; this is issue-level, not
  proximity-level)
- The full contents of `~/.config/opencode/skills/open-review-pr/references/review/review-checklist.md` and
  `references/finding-format.md`

Brief every agent per `references/review/agent-briefing.md`, supplying the three things it
asks the calling skill for:
- **Review root:** the clone at `/tmp/review-{repo}-pr{id}`.
- **Verifier step:** Step 7 assigns `certainty`; finders leave it empty.
- **Intent spec:** the **PR description** is primary and authoritative — don't flag scope
  it legitimately covers.

**Always also run the obligations pass** (`~/.config/opencode/skills/open-review-pr/references/review/obligations.md`) —
one agent that hunts for what *isn't* there, through its two lenses: files that should have
changed alongside this PR but didn't (a stale doc table, an unregistered flag, a missing e2e
suite), and requirements the spec asked for that the PR missed. Tell it which spec source
Step 3 established. **Lens 2 is gated on a real one existing** — for a PR the description
usually is one; if the description is empty/thin and there's no ticket or spec file, the
agent skips Lens 2 and you note the skip in Step 9's Coverage notes.

**Also spawn one `smells` agent** (`~/.config/opencode/skills/open-review-pr/references/review/smells.md`) — **skipped
entirely on the `tiny` tier**. Its whole output is a single roundup of structural nits, not
individual findings. It is the only agent that emits smells, so there is nothing to dedupe.

**In parallel, spawn the PR orientation brief** (`references/orientation.md`) — a
dedicated agent named `orientation`, spawned with a mid-tier model override, that
synthesizes the PR description + ticket + commits
+ a quick structural read of the diff into a short, chat-only "what this PR does and how"
narrative, presented before the findings in Step 9. On a `tiny` PR the main agent can
write it directly instead. It is the only fan-out member carrying a model
override, and the reason is specific: its output is chat-only and never becomes a finding, so
a cheaper model cannot lower the review's recall ceiling. Every other agent stays on the
session model, because verification is subtractive and the finder stage sets a ceiling
nothing downstream can raise.

**Large-PR mode** triggers three concrete additions, not just "more agents":
1. **Partition by area** (frontend / backend / tests / infra) across enough agents to
   cover the diff — this is now threshold-gated (fires reliably at the size above),
   not left to a subjective judgment call.
2. **Always spawn one additional security/permissioning specialist agent**, regardless
   of the area split — a full pass focused only on the security + permissioning items
   in the checklist, so that risk-category attention doesn't get diluted as the diff
   grows (partitioning by area alone still runs the entire checklist thin over more
   surface).
3. Every agent's caller/consumer-tracing instruction above matters most here — call it
   out explicitly when briefing large-PR-mode agents.

Say the size tier and agent count in the run log either way.

## Step 6 — Consolidate

Merge all agents' findings. **Dedupe** overlapping findings (same file+line+issue),
keeping the clearest write-up and highest-support certainty. Rank by
severity → certainty → impact. Do **not** number them yet — verification comes first.

## Step 7 — Adversarial verification (anti-hallucination)

Follow `~/.config/opencode/skills/open-review-pr/references/review/verification.md` — the **review root is the clone**
`/tmp/review-{repo}-pr{id}`. Spawn **fresh** full-context verifier agents (that did not
produce the findings): each re-judges its finding from scratch, argues both sides, traces
every caller in the clone, and **assigns a blind `0-100` certainty** (finders left it
empty). Confirm each kept finding's line with `~/.config/opencode/skills/open-review-pr/bin/confirm-line.sh`; run the
**second inverted refuter + dispute** path for any `Critical`/`security` finding. Drop
refuted, apply `needs-adjustment` corrections, keep `confirmed`. Log one line:
dropped/adjusted/disputed counts.

If Step 5 triggered **large-PR mode**, the shared `verification.md` also runs a
**coverage-gap pass** — a fresh agent hunting for false negatives (areas that got zero
findings) rather than false positives. Any findings it produces join the pool below.

## Step 8 — Materiality triage

Follow `~/.config/opencode/skills/open-review-pr/references/review/triage.md` (the "would a competent senior reviewer
actually post this" bar). After verification, score every **surviving** finding given the
PR's Step 5 size tier, drop scores below 4, and cap `Minor` findings shown — never
capping `Critical`/`Important`. Log one line: how many were dropped by score vs.
suppressed by the cap.

## Step 9 — Present the orientation brief, then the numbered findings

**First, print the PR orientation brief** from Step 5 (`references/orientation.md`) — the
chat-only "what this PR does and how" narrative — so the user has the map before the pins.
It's context to follow/veto the review, not a finding; never post it to the PR.

Then number the post-triage survivors `1..N` and print them (format per
`references/finding-format.md`) in a natural reviewer voice
(`~/.config/opencode/skills/open-review-pr/references/review/voice.md`): **render any `certainty < 60` finding as a
question** to the author, vary openers, keep the fix advisory.

**Then, if the smell agent produced one, add the roundup as the final numbered item** — the
single "minor / optional, safe to merge as-is" block, in the shape from
`~/.config/opencode/skills/open-review-pr/references/review/smells.md`. It gets a number like any other item so the user
can select or skip it. If the agent found nothing, or was skipped on a `tiny` PR, print
nothing at all.

Add a one-line **Coverage notes** (no silent caps): name anything that bounded the pass —
a failed/timed-out agent, a `Minor`-cap suppression, an area skipped, an unresolved
dispute, a claim that couldn't be probed, **the smell agent being skipped on a `tiny` PR,
or obligations Lens 2 being skipped for want of a real spec source**. Don't present a
bounded pass as "clean."

Ask the user to reply with the numbers to post (e.g. `1, 4, 5, 8`). **Post nothing yet.**

## Step 10 — Re-check PR state before posting

The PR can move on while you were reviewing it — new commits may already fix a
selected finding, and another reviewer may have posted the same issue in the
meantime. Re-check **only the findings the user selected** in Step 9, right before
Step 11 posts anything. Full procedure in `references/posting.md`. In short:

- **New commits** (source branch head changed since Step 2's item 1 `source_commit`) → pull
  them into the clone. For a selected finding whose file was touched: if its quoted
  snippet still greps, it's unaffected; if not, **don't assume it's fixed** — do a real
  resolution check (probe re-run if one exists, otherwise diff + code read) before
  deciding to skip, re-anchor, or post with a note of uncertainty.
- **New comments** (ids not in Step 2's item 3 snapshot, not your own) → if one already
  raises the same issue as a selected finding, post that finding as a **reply** under
  it instead of a new top-level comment.

Log one line summarizing what changed (or that nothing did) before proceeding to
Step 11.

## Step 11 — Post the selected comments

Follow `references/posting.md`.

**The optional roundup, if selected, posts as a single `general` comment** — never inline, since
it spans several files. Use the general rung of `posting.md`'s comment-shape ladder directly
rather than starting at inline and letting it fall through. It carries no line anchor of its
own; each of its lines was already confirmed by the smell agent.

For every other selected finding: **before posting, re-confirm its line
number** with `~/.config/opencode/skills/open-review-pr/bin/confirm-line.sh` (never trust an LLM-remembered line number),
and compose the body in the collegial reviewer voice from
`~/.config/opencode/skills/open-review-pr/references/review/voice.md` (advisory "Suggested:"; a `certainty < 60` finding
posts as a question). Post inline anchored to file:line, with general-comment and
paste-text fallbacks. Report a per-comment success/fail summary.

## Step 12 — Merge-risk note (to the user, never posted)

End your output with a short **private** note to the user — this is **for the chat
only; never post it to the PR**. Give a one-line "if this merged without addressing
anything, is it the end of the world?" verdict, driven by the most severe surviving
finding:
- **LOW** — nits/cosmetics/optional cleanups only. Safe to merge; address at leisure.
- **MEDIUM** — real issues worth fixing, but no data-loss/security/outage risk.
- **HIGH** — a `Critical` finding (security hole, data loss, crash, broken core
  behavior). Should not merge as-is.

Format, e.g.:
`Merge risk: HIGH — F3 (auth check missing on the delete endpoint) is a real hole; everything else is safe to defer.`

Base it strictly on the **verified** findings, and be honest when the answer is "not
the end of the world."

## Step 13 — Optional post-then-verify follow-up

After posting, **offer** to follow the PR and verify the author's fixes rather than
accepting a "done" blindly. Only run it if the user wants to wait — it can span a while.
Full procedure in `references/follow-up.md`.

## Step 14 — Cleanup

When the user signals they're finished (e.g. "done reviewing"), follow
`references/cleanup.md` to remove the clone. Until then — and for the duration of any
Step 13 follow-up — keep it so re-verification and follow-up questions can reference the
code.
