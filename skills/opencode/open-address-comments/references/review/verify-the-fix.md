# Verify the fix (shared) — don't accept "fixed" on faith

Used whenever a finding is claimed to be resolved and we need to know whether it
**actually** is — before we say "fixed" (author side, `address-comments`) or before we
accept the author's "done" and move on (reviewer side, `review-pr`). A fix that looks
plausible but doesn't hold is worse than no fix, because everyone stops looking.

Throughout, **"root"** is the tree to check against: the real working tree after our own
edit (author side), or the freshly-updated clone at the new head (reviewer side — bring
it current with `new-commits.sh` first).

## The check, in order of authority

1. **Re-run the confirming probe (most authoritative).** If the finding was originally
   confirmed by a probe script (per `verification.md` and `~/.config/opencode/skills/open-address-comments/references/probing.md`),
   run that **same probe** against `root` now. This only counts if the probe was **red
   before** the fix — i.e. it genuinely reproduced the bug on the unfixed code against a
   clear oracle (probing.md G2). A probe that was never shown red proves nothing when it
   now passes; it may simply never have exercised the defect. Given a probe that *was* red
   before, a green run now is the strongest possible evidence the fix landed — trust a real
   red→green over any re-read.
2. **Resilient-anchor resolution check (when there's no probe).** Don't rely on the old
   quoted snippet still greppable — a refactor/rename moves it without fixing anything.
   Instead locate the code now via a **resilient anchor** (the containing
   function/symbol name from the finding's evidence), read it, and judge against the
   finding's *stated* defect: is the described problem still there?
   ```bash
   ~/.config/opencode/skills/open-address-comments/bin/confirm-line.sh <root>/<path> '<resilient anchor: function/symbol name>'
   ```
3. **Trace, if the fix claims to handle a class.** If the original finding was about a
   *class* of bug (not one instance), check the sibling sites too — a fix that patches
   the one line the reviewer quoted but leaves the class open is `still-present`.

## Verdicts

- `resolved` — the probe passes, or the code no longer exhibits the defect. Author side:
  now you may say "fixed" and describe what changed. Reviewer side: reply confirming.
- `still-present` — the defect (or its class) survives. Author side: keep working; do
  **not** draft a "fixed" reply. Reviewer side: reply that it still reproduces, with the
  fresh evidence (the probe output or the anchor + why).
- `unclear` — can't positively confirm either way. Say so honestly rather than claiming a
  verdict: author side, reply describing what you changed and that you couldn't fully
  verify; reviewer side, note the uncertainty and ask the author to confirm.

## Hard rule

**Never claim `resolved` without doing one of the checks above.** "I edited the file so
it's fixed" is not verification. The whole point of this step is that the edit and the
resolution are different facts.
