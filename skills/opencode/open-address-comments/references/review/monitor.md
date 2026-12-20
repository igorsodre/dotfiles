# Monitor PR activity (shared) — wait for a human reply, then act

A reusable "wait for the PR to move, then re-verify" step. Used after posting review
comments (`review-pr`, to check the author's fixes) or after posting replies
(`address-comments`, to catch the reviewer's counter-reply). Unlike a CI/bot poller,
this watches for **human** activity: new commits on the source branch and new comments
from someone other than us.

This step is **opt-in** — offer it; run it only if the user wants to wait. It can span a
long time, so it must use real scheduling, not busy-waiting.

## Waiting mechanics

- Use **`ScheduleWakeup`** (or **`Monitor`** with an `until`-loop) for the waits.
  **Never chain short `sleep`s** — pick an interval matched to how fast the author is
  likely to respond (tens of minutes, not seconds), and let the wakeup re-invoke you.
- Each tick, fetch the two signals via the Bitbucket MCP (or `bb-api.sh` on transport
  failure):
  - **New commits:** compare the source-branch head to the last one you saw. The git
    side of this is `~/.config/opencode/skills/open-address-comments/bin/new-commits.sh --dir <clone> --prior <sha> --branch
    <src>` (reviewer side, which has a clone); on the author side, a `bb_get` of the PR's
    `source.commit.hash` is enough to notice movement.
  - **New comments:** `bb_get …/comments`; keep entries whose `id` is not in your
    baseline snapshot, that aren't `deleted`, and that aren't authored by you (filter
    your own `[…]`-prefixed comments and your uuid). `open-comments.sh --me <uuid>` does
    this filtering.
- **Stop conditions:** the author replied/pushed (→ act), the PR merged/declined/closed
  (→ report and stop), or a sensible max number of ticks elapsed with no activity (→ stop
  and tell the user, offer to keep watching). Never loop forever.

## Re-resolve mutable state right before any post (mandatory)

The PR is live the whole time you're scoring/composing. **Immediately before the first
comment-create call**, re-resolve both mutable inputs:

- **Head SHA** — if it moved since you last checked, your finding may describe code the
  author already changed. Reconcile before posting (re-verify against the new head; don't
  post against a line that no longer exists).
- **Comment list** — re-fetch. The author may have replied on a thread you're about to
  duplicate, or resolved one you're about to reply to.

This is the single cheapest guard against posting a stale or duplicate comment, and it's
non-negotiable for any unattended/scheduled run.

## Then act

Hand the detected change to the relevant step:
- Reviewer side (`review-pr`): for each posted finding whose file the author touched, run
  `verify-the-fix.md` against the updated clone and reply **confirming** or
  **re-flagging** — never accept "done" blindly.
- Author side (`address-comments`): treat the reviewer's counter-reply as a new comment
  to assess (back through the skill's verification + reply flow).
