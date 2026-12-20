# Follow-up — post, then verify the author's fixes

Reached from the final follow-up step, and **only if the user opts in** — it can span a
while. The point: don't accept a "done" blindly.

Follow `references/review/monitor.md` for the watching mechanics: use
`ScheduleWakeup`/`Monitor`, never chained sleeps.

## What to watch

- **New commits** — `bin/new-commits.sh` against the clone.
- **Replies** on the threads you posted.

## When one arrives

Re-verify **that specific finding** with `references/review/verify-the-fix.md`:
re-run its probe if it had one (authoritative), else a resilient-anchor read against the
updated clone. Then reply according to the verdict:

- **`resolved`** — a short confirming reply ("verified on the new commit — thanks").
- **`still-present`** — reply that it still reproduces, with the fresh evidence (probe
  output, or the anchor plus why). **Never `request-changes` on your own initiative** —
  surface a still-open `Critical`/`security` finding to the user and let them decide.
- **`unclear`** — say you couldn't fully confirm, and ask the author.

## Guardrails

- **Re-resolve the head SHA and comment list immediately before any reply** (per
  `monitor.md`), so you don't talk past something that just landed.
- Stop when the PR merges or closes, or when the user ends the watch.
- Keep the clone alive for the duration — cleanup waits until the watch is over.
