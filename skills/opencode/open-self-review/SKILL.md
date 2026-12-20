---
name: open-self-review
description: Reviews your current working branch before PR readiness, verifies findings adversarially, and then produces a fix plan only after user go-ahead.
compatibility: opencode
metadata:
  category: quality
  scope: current-working-branch
  workflow: review-verify-triage-plan
---

# open-self-review

Perform a thorough, low-bias review of the **current working branch** before it's
marked ready, then **enter plan mode with a plan to fix the findings**. Optional input:
a Jira ticket link/key for intent context.

**Tone:** be pragmatic. If the code solves the problem in a good way — even one you
wouldn't have chosen — let it go. Flag things that are wrong, risky, or clearly
worse, not things that are merely different from your preference.

**Verification capability (you and every sub-agent):** you are allowed to build and
execute **probe scripts**, and to **search online**, to confirm or refute any
suspicion. Probing is **heavily encouraged** — it is the single most effective guard
against hallucinated findings. Whenever a finding's soundness can be checked by
running something (reproduce the bug, exercise the edge case, validate a library/API
contract), **run it** rather than reasoning in your head; a finding you could have
probed but didn't deserves a plainer "I think" hedge in its own wording, not just
confident assertion. **This runs in the user's real
working tree** — probes are disposable and **strictly non-mutating**: write them only
to the scratchpad or a `.probe/` dir, and **never** modify tracked files,
`git add`/commit/push/checkout/reset/stash, hit production with real credentials, or
run destructive commands. Cite any probe result or external source in the finding's
Evidence.

Work through the steps in order. Read the referenced files at the point they're needed.

---

## Step 1 — Build the diff + size the review (one script)

Run the shared scope script — it fetches origin, detects the base, computes the
merge-base, saves the diff, counts changed lines/files, derives the size tier, and lists
untracked files, all deterministically (nothing summed by hand):

```bash
~/.config/opencode/skills/open-self-review/bin/review-scope.sh          # --base <ref> to override the base; --dir <path> if not cwd
```

It prints JSON: `{base, merge_base, diff_path, lines_changed, files_changed, size_tier, untracked}`.

- Use **`size_tier` verbatim** to gate Step 3 — it encodes the tiny/normal/large
  thresholds once, shared with review-pr, so a silent miscount can't change the review.
- `diff_path` is the saved working-tree-vs-merge-base diff (committed + staged + unstaged,
  excluding changes that landed on the base after the fork point). Hand it to the agents.
- `untracked` are new files `git diff` won't show — include them in scope and give the
  list to the agents.
- If the diff is empty **and** `untracked` is empty, tell the user there's nothing to
  review and stop.

Then check for an interrupted run. A long pass killed by an API limit leaves recoverable
work, and recovery only happens if you look for it:

```bash
LEDGER=$(~/.config/opencode/skills/open-self-review/bin/run-ledger.sh --skill self-review --target '<current-branch>')
[ -f "$LEDGER" ] && cat "$LEDGER"
```

If it exists, say which step the previous run reached and which agents failed, then offer to
resume. Resume with the `task` tool using the recorded `task_id` — it reuses the session with
full history. **Recording the id at spawn is mandatory here**: opencode's abort path prints
"Tool execution aborted" without a session identifier, and the upstream request to surface it
was closed as not planned, so the manifest is the only place that id survives. Keep every
`returned` agent's output from the ledger's `## Consolidated` section and continue from the
recorded step.


## Step 2 — Establish intent (optional ticket, else branch signals)

See `~/.config/opencode/skills/open-self-review/references/review/review-checklist.md` for the full guardrails. Precedence:
1. **Ticket** (only if a link/key was supplied): extract the first `[A-Z]+-\d+` key and
   fetch via Atlassian MCP `getJiraIssue` (summary + description). Best-effort: empty
   ticket → use branch signals; fetch error → continue and note it. A branch doing
   **more** than the ticket is expected and **not** a finding. Note there is **no curl
   fallback for Jira** (the local `ATLASSIAN_API_TOKEN` is Bitbucket-scoped only — see
   `~/.config/opencode/skills/open-self-review/references/bitbucket-fallback.md`), so a `getJiraIssue` failure means
   falling back to branch signals, not retrying by another route.
2. **Branch signals:** commit messages (`git log origin/main..HEAD` — subjects + bodies)
   and the branch name. This is the primary intent source when there's no ticket.
3. **If intent is still unclear, ask the user directly now with the `question` tool — don't wait for the
   findings.** A vague branch name plus thin/absent commit messages plus no ticket is a
   signal to stop and ask before Step 3, not to spawn review agents on
   a guess and hope a passive `clarification` finding surfaces the gap later. Only fall
   back to a `clarification` finding if the ambiguity only becomes apparent once the
   agents are digging into the diff.

## Step 3 — Size the review, then spawn agents

Use Step 1's **`size_tier`** to size the review before spawning anyone — don't run the
same fixed agent count on every branch regardless of size.

**Size tiers (from `size_tier`):**
- **`tiny`**: spawn **1** `reviewer` agent. Multiple independent full-checklist
  passes on a 5-line diff reliably manufacture low-value findings just to have something
  to report; one agent plus the Step 6 materiality triage is enough signal at this
  size.
- **`normal`**: spawn **≥3** `reviewer` agents in parallel (one message, multiple
  `task` calls) to reduce self/author bias.
- **`large`** (large-branch mode): see below.

Give **each** agent (all tiers):
- The intent (ticket summary/description or "none") + commit-message/branch summary
- The `diff_path` from Step 1 and the **repo root (the real cwd)**
- The untracked-file list
- The full contents of `~/.config/opencode/skills/open-self-review/references/review/review-checklist.md` and
  `references/finding-format.md`

Brief every agent per `references/review/agent-briefing.md`, supplying the three things it
asks the calling skill for:
- **Review root:** the user's real working tree — so probes stay strictly non-mutating and
  never touch the real branch.
- **Verifier step:** Step 5 assigns `certainty`; finders leave it empty.
- **Intent spec:** commit messages plus the optional ticket, from Step 2.

**Always also run the obligations pass** (`~/.config/opencode/skills/open-self-review/references/review/obligations.md`) —
one agent (or folded into an existing finder on a `tiny` diff) that hunts for what *isn't*
there, through its two lenses: files that should have changed alongside this branch but
didn't, and requirements the spec asked for that the branch missed. Tell it which spec
source Step 2 established — **Lens 2 is gated on a real one existing** (a ticket with
content, or a spec file). If Step 2 fell back to branch signals alone, say so: the agent
skips Lens 2 and you note the skip in Step 7's Coverage notes.

**Also spawn one `smells` agent** (`~/.config/opencode/skills/open-self-review/references/review/smells.md`) — **skipped
entirely on the `tiny` tier**. Its whole output is a single roundup of structural nits, not
individual findings. It is the only agent that emits smells, so there is nothing to dedupe.

**Large-branch mode** (`size_tier: large`) triggers three concrete additions, not just
"more agents":
1. **Partition by area** (frontend / backend / tests / infra) across enough agents to
   cover the diff — threshold-gated, not left to a subjective judgment call.
2. **Always spawn one additional `reviewer` as the security/permissioning specialist** (name it `security-spec`), regardless
   of the area split — a full pass focused only on the security + permissioning items
   in the checklist, so risk-category attention doesn't get diluted as the diff grows.
3. Every agent's caller/consumer-tracing instruction above matters most here — call it
   out explicitly when briefing large-branch-mode agents.

Say the size tier and agent count in the run log either way.

## Step 4 — Consolidate

Merge all agents' findings. **Dedupe** overlapping findings (same file+line+issue),
keeping the clearest write-up. Rank by severity → impact. Do **not** number them yet —
verification comes first.

## Step 5 — Adversarial verification (anti-hallucination)

Follow `~/.config/opencode/skills/open-self-review/references/review/verification.md` — the **review root is the real
working tree**. Spawn **fresh** full-context verifier agents (that did not produce the
findings): each re-judges its finding from scratch, argues both sides, traces every
caller, and **assigns a blind `0-100` certainty** (the finders left it empty). Probing is
the primary tool — verifiers write and run probe scripts to confirm or refute. **Confirm
every kept finding's line with `~/.config/opencode/skills/open-self-review/bin/confirm-line.sh`** (`NO_MATCH` ⇒ refuted,
different line ⇒ corrected). Drop refuted, apply `needs-adjustment` corrections, keep
`confirmed`; run the **second inverted refuter + dispute** path for any `Critical`/
`security` finding. Log one line: dropped/adjusted/disputed counts.

If Step 3 triggered **large-branch mode**, the shared `verification.md` also runs a
**coverage-gap pass** — a fresh agent hunting for false negatives (areas that got zero
findings) rather than false positives. Any findings it produces join the pool below.

## Step 6 — Materiality triage

Follow `~/.config/opencode/skills/open-self-review/references/review/triage.md` (the "would I actually act on / mention
this" bar). After verification, score every **surviving** finding given this branch's
`size_tier`, drop scores below 4, and cap `Minor` findings shown — never capping
`Critical`/`Important`. Log one line: how many were dropped by score vs. suppressed by
the cap.

## Step 7 — Present findings + merge-risk note

- Number the post-triage survivors `1..N` and print them (format per
  `references/finding-format.md`). **Render any finding with `certainty < 60` as a
  question** (per `~/.config/opencode/skills/open-self-review/references/review/voice.md`) rather than an assertion, and
  keep the overall tone conversational.
- **Then print the smell roundup**, if the agent produced one — the single "minor /
  optional, safe to merge as-is" block carrying smells AND high-certainty Minor findings,
  in the shape from
  `~/.config/opencode/skills/open-self-review/references/review/smells.md`. It goes **after** the numbered findings. If the
  agent found nothing, or was skipped on a `tiny` diff, print nothing at all.
- Add a one-line **Coverage notes** (no silent caps): name anything that bounded the pass
  — a failed/timed-out agent, a `Minor`-cap suppression, an area skipped, an unresolved
  dispute, a claim that couldn't be probed, **the smell agent being skipped on a `tiny`
  diff, or obligations Lens 2 being skipped for want of a real spec source**. If a bound was applied, don't report the pass
  as "clean"; say what wasn't covered.
- End with a chat-only **merge-risk note** (for the chat only — it goes nowhere else):
  a one-line "if this merged unaddressed, is it the end of the world?" verdict keyed to
  the most severe verified finding:
  - **LOW** — nits/cosmetics/optional cleanups only; safe to merge, address at leisure.
  - **MEDIUM** — real issues worth fixing, but no data-loss/security/outage risk.
  - **HIGH** — a `Critical` finding; should not merge as-is.
  Format, e.g.: `Merge risk: MEDIUM — F2 and F4 are real bugs but recoverable; the rest are nits.`

**Stop here.** Do not switch to plan mode yet — wait for the user's next message.
Treat any reply that isn't a clear go-ahead (e.g. a question, a pushback on a finding,
more context) as feedback on the findings: fold it in, adjust the list if warranted, and
re-present. Only when the user clearly signals they're ready — e.g. "make plan", "let's
plan", "ok plan it" — proceed to Step 8.

## Step 8 — Enter plan mode with a fix plan

Once the user has given the go-ahead, switch to plan mode (or equivalent planning behavior), then devise a plan that
addresses **all** findings: group by finding number, and for each give its `file:line`,
the problem, and the proposed fix (reuse existing utilities/patterns where relevant).
Where a finding identified a deletion/replacement opportunity, the plan's fix should
reflect that recommendation, not just a patch around it. This is where the user
reviews, trims, and adjusts before confirming. **Do not edit any code yourself** — this
skill only reviews and plans; implementation happens after the user approves the plan.
