# Reply style (address-comments)

The cross-cutting voice — conversational, advisory, warm even when disagreeing, varied
openers, questions for low-confidence items — lives in the shared
`~/.config/opencode/skills/open-address-comments/references/review/voice.md`. This file adds only what's specific to **replies
you post as the PR author**.

These replies are posted **as the user, in first person** — they appear under their name
on the PR. Write them the way a friendly, competent developer answers a reviewer.

## Reply-specific rules

- **First person.** "Good catch — fixed." not "The author has addressed this."
- **Plain text, copy-paste-ready.** The user may copy a reply out of the terminal.
  **Never** start any line with a `|` character (no quote-bars, no table pipes). Avoid
  heavy markdown; a sentence or two is best.
- **Only claim "fixed" for a verified fix.** The verify-the-fix step (see the skill's
  flow) gates this: if the fix was confirmed `resolved`, say what changed; if `unclear`,
  say what you changed and that you couldn't fully verify — don't overclaim.
- **Vary your openers** (per `voice.md`) — don't start every reply with "Good catch."

## Templates (adapt, don't paste verbatim — and don't reuse the same opener twice)

**CONFIRMED — fixed as proposed:**
> Good catch — fixed. <one line on what changed>

**CONFIRMED — fixed a different way than proposed:**
> Agreed there's an issue here. I went with <approach> instead of <proposal> because
> <reason: simpler / covers the whole class / more correct> — <one line on what changed>.

**CONFIRMED — fix couldn't be fully verified:**
> Made the change (<what changed>), though I couldn't fully confirm it end-to-end — worth
> a second look if you have a repro handy.

**REFUTED — not an issue:**
> I don't think this one applies — <plain reason with the evidence, e.g. "`x` is already
> guarded by the null check on line N">. Happy to revisit if I'm missing something.

**UNCLEAR — clarification question:**
> Want to make sure I follow — <specific question>? Depending on that I'll either
> <option A> or <option B>.

## Reminder

The user reviews and **edits** these drafts, then **picks** which to post. Present them
numbered and plainly so editing and selection are easy.
