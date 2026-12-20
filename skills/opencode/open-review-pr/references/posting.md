# Posting comments (Bitbucket API + fallbacks)

Runs as **Step 8**, only for findings the user selected by number — but first **Step
7.5** below re-checks PR state. Use the Bitbucket MCP `bb_get`/`bb_post`.

The "fallbacks" in this file's title are **comment-shape** fallbacks (inline → file-level → general).
They are separate from the **transport** fallback: if the MCP itself fails, serve each of those attempts
through `~/.config/opencode/skills/open-review-pr/bin/bb-api.sh` instead — see `~/.config/opencode/skills/open-review-pr/references/bitbucket-fallback.md`. Switching
transport never changes which findings get posted; only the user's selection decides that.

## Step 10 — Re-check PR state before posting

Do this once, before posting any selected finding.

### New commits?

Use the shared helper — it compares the current head to the `source_commit` captured in
Step 2's item 1, and if the branch moved, lists the touched files and brings the clone up to
date in one deterministic step:

```bash
~/.config/opencode/skills/open-review-pr/bin/new-commits.sh --dir /tmp/review-{repo}-pr{id} \
  --prior {source_commit} --branch {source_branch}
```

It prints `{changed, old, new, touched_files}`.

- `changed: false` → nothing moved; skip to "New comments?" below.
- `changed: true` → for each **selected** finding whose `file` is in `touched_files`,
  re-confirm its quoted snippet in the now-updated clone:
  ```bash
  ~/.config/opencode/skills/open-review-pr/bin/confirm-line.sh /tmp/review-{repo}-pr{id}/<path> '<shortest unique substring>'
  ```
   - **Still matches** (a line number is printed) → unaffected; post as planned, using the
     confirmed line number.
   - **No match** → **don't treat this as proof the issue was fixed.** A missing exact
     snippet is just as often a refactor/rename/reformat as an actual fix, so do a real
     resolution check per `~/.config/opencode/skills/open-review-pr/references/review/verify-the-fix.md` (re-run the
     confirming probe if one exists — authoritative — else a resilient-anchor read
     against the updated clone). Then:
     - **`resolved`** (probe passes, or the code no longer exhibits the defect) → don't
       post it. Record it as `SKIPPED (addressed by new commit — verified)` for Step 8's
       summary.
     - **`still-present`, just moved** → grep the resilient anchor to find its new
       location, `confirm-line.sh` that line, and post at the corrected line.
     - **`unclear`** (can't positively confirm either way) → post it anyway —
       dropping a possibly-real, possibly-unfixed bug is worse than an occasional
       redundant comment — but note the uncertainty in Step 8's summary: `posted — new
       commits touched this file, resolution unclear, please verify it's still needed`.
   - Findings whose file wasn't touched are unaffected — post as planned.

### New comments?

1. Re-fetch `GET /repositories/{ws}/{repo}/pullrequests/{id}/comments` with the same jq
   as Step 2's item 3. Diff against that snapshot by `id`: keep entries with an `id`
   not in that snapshot, `deleted: false`, and whose `raw` does **not** contain the
   `[OpenCode · F` marker (that's your own earlier posting, not someone else's).
2. For each new comment, judge whether it targets the same **issue** as one of the
   **selected** findings — same file/line/underlying problem, not just physical
   proximity. Same bar as the existing-comment dedup guardrail in
   `~/.config/opencode/skills/open-review-pr/references/review/review-checklist.md`.
3. Any selected finding that overlaps a new comment: don't post it as a fresh
   top-level comment. Post it as a **reply** under that comment instead — see "Reply
   under an existing comment" below.
4. New comments with no overlap are just other review activity — ignore them.

Log one line, e.g.:
`Re-check: 1 new commit landed (touched apps/api/foo.ts) — F2 verified addressed,
skipping. 1 new comment from @reviewer overlaps F4 — will post as a reply. F1, F3
unaffected.`
or, if nothing changed: `Re-check: no new commits or comments since Step 2.`

## Confirm the line number before posting (mandatory)

Never post using an LLM-remembered line number. For each selected finding, re-derive
the anchor line from the checked-out code:

```bash
~/.config/opencode/skills/open-review-pr/bin/confirm-line.sh /tmp/review-{repo}-pr{id}/<path> '<shortest unique substring from the finding's quoted code>'
```

Use that line as `to`. If it prints `NO_MATCH` (e.g. the finding survived earlier but the
snippet can't be located now), **do not** guess — post it via the general-comment
fallback (step 2 below) naming the approximate location, or surface it as paste-text.
This is the last guard against a comment landing on the wrong line.

## Voice when composing the comment body

The `content.raw` you post **is** the finding rendered as shown to the user. Keep it in a
natural, collegial reviewer voice (`~/.config/opencode/skills/open-review-pr/references/review/voice.md`): advisory
"Suggested:", varied openers, warm even when it's a problem. A finding with
`certainty < 60` posts as a **question** to the author, not an assertion.

## Inline comment (preferred)

```
POST /repositories/{ws}/{repo}/pullrequests/{id}/comments
body:
{
  "content": { "raw": "<the full formatted finding text>" },
  "inline": { "path": "<repo-relative/path>", "to": <new-file-line> }
}
```

- The `content.raw` is the finding rendered exactly as shown to the user (the
  `[OpenCode · F<k>] · …` header + summary + Evidence + Suggested fix). Markdown is
  supported in `raw`.
- **`to`** = line number in the **new** (post-change) file. Use **`from`** instead of
  `to` when the comment targets a **removed** line (old file). Use only one.
- The `path` must be the exact repo-relative path from the diff.
- Add a `jq` filter to the response, e.g. `{id: id, ok: `true`}`, to keep it cheap.

## Reply under an existing comment (independent-confirmation case)

Used for any selected finding that Step 10 matched to a **new comment from someone
else** raising the same issue.

```
POST /repositories/{ws}/{repo}/pullrequests/{id}/comments
body:
{
  "content": { "raw": "Found this independently in our own review — confirming the same issue:\n\n<the full formatted finding text>" },
  "parent": { "id": <the existing comment's id> }
}
```

- Omit `inline`/`path`/`to`/`from` entirely — a reply inherits the parent comment's
  anchor location.
- If this POST fails (4xx), fall back to the chain below, keeping the confirmation
  line and adding which comment it echoes, e.g. "(confirming the same issue raised in
  the comment above; reply-threading failed, posting standalone)".

## Fallback chain (per comment)

1. Inline POST (or the reply POST above, when Step 10 matched this finding to an
   existing comment).
2. If it fails (bad anchor / path not in diff / 4xx), **retry once as a general
   comment** — omit `inline`/`parent` entirely and prepend the location (or the
   echoed-comment note) to the body:
   `content.raw = "**" + path + ":" + line + "**\n\n" + <finding text>`.
3. If that also fails, **print the exact raw text** in the chat so the user can paste
   it manually. (The user has explicitly accepted this fallback.)

## Reporting

After processing all selected findings, print a per-comment summary, e.g.:

```
Posted:
  #1  inline   ✓  apps/api/.../foo.ts:20
  #2  SKIPPED     addressed by new commit — verified fix present, not posted
  #4  general  ✓  (inline anchor rejected, posted as general comment)
  #5  MANUAL   ✗  posting failed — raw text above, paste manually
  #6  reply    ✓  posted under @reviewer's comment (id 4821) — independent confirmation
  #7  inline   ✓  apps/api/.../bar.ts:35  (new commits touched this file, resolution unclear — please verify it's still needed)
```

Never post anything the user didn't select. Never approve/merge/decline the PR — this
skill only adds comments.
