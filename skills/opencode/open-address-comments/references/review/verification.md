# Adversarial verification (shared, anti-hallucination)

Runs after consolidation and **before** anything is shown to the user (Step 5 in
self-review, Step 7 in review-pr). Purpose: catch hallucinated findings — wrong line
numbers, quoted code that doesn't exist, imagined data/control flow, bogus library
claims — and assign each surviving finding an honest, full-context **certainty**.

Throughout, **"review root"** means the tree the finding lives in: the real working
tree for self-review, the `/tmp/review-{repo}-pr{id}` clone for review-pr. Substitute
it wherever a path is needed.

## One full-context verifier per finding

- Spawn **fresh independent verifier agents** — agents that did **not** produce the
  findings, so they can't self-confirm.
  - Small set: one verifier per finding. Large set: batch a few per verifier.
  - **High-stakes findings** (`Critical`, `security`, or `impact: high`): see
    "High-stakes: second inverted refuter" below.
- Give each verifier a single finding (verbatim) + the review root + the diff path.

The verifier does **not** stop at the diff excerpt — that's the whole point. A cheap
excerpt-only scorer anchors on the finder's wording; only a full-context, caller-tracing
pass corrects the score reliably.

## Verifier instructions (give verbatim)

> **Re-judge this finding from scratch. Argue both sides before you score.**
> Do not rely on the diff excerpt. Instead:
> - Read the **full source** of every file the finding touches, plus the files it
>   imports from and the files that import it.
> - **Trace every caller/consumer** of the affected symbol (`grep` the whole review
>   root, not just the diff). Note whether any consumer already guards, caps, memoizes,
>   or otherwise neutralizes the problem.
> - Estimate the **realistic** data size, call frequency, and hot-path exposure — is the
>   affected path user-awaited, background, or effectively dead?
> - Check for existing tests that already cover or would mask the behavior.
>
> **Probe, don't theorize (heavily encouraged).** Your strongest tool is running code:
> build and execute a throwaway probe (a one-off test / REPL snippet / minimal repro) to
> see whether the claimed behavior actually happens, and search the web to check any
> library/API/CVE claim against the version in use. Prefer an empirical result over an
> argument — probing is the main reason this pass catches hallucinated findings.
> **Follow `~/.config/opencode/skills/open-address-comments/references/probing.md`** — your certainty score depends on getting
> this right: exercise the **real** code, not a paraphrase of it; give the probe an
> explicit oracle and make sure it goes **red on the current code** before you trust it (a
> probe that passes on the code under review proves nothing); for a race/async-ordering/
> timing finding, **never** treat one clean run as a refutation — force it (repeated runs,
> fake timers, seeded RNG) or mark it reasoned-not-reproduced and lower certainty; and
> coverage-qualify any non-repro (a probe that never reached the path is inconclusive, not
> a refutation). Probes are disposable and **strictly non-mutating**: scratchpad or a
> `.probe/` dir only; never modify tracked files, `git add`/commit/push/checkout/reset/
> stash, hit production with real credentials, or run destructive commands.
>
> Then, having genuinely tried to **refute** the premise and also to **rescue** it (maybe
> the finder under-framed the blast radius), return:
> - `verdict`: `confirmed` | `refuted` | `needs-adjustment`
> - `evidence_class`: one of `reasoned` | `read+traced` | `probed` | `probed+survived` —
>   how you actually established this, not how sure you feel. `reasoned` = you read the diff
>   and nothing else; `read+traced` = you read the full file and followed its callers;
>   `probed` = a script reproduced it; `probed+survived` adds that no counter-explanation
>   held up.
> - `certainty`: **0-100**, using the rubric in `finding-taxonomy.md`. **The class you just
>   reported fixes the band** — `reasoned` 0-44, `read+traced` 45-74, `probed` 75-99,
>   `probed+survived` 100 — and the number only positions the finding within it. Report the
>   class honestly first and let the number follow; a high number under a `reasoned` class
>   is a contradiction, not a strong finding. *(You are deliberately not told any
>   publish/question threshold — just report the true class and number.)*
> - `corrected_file?`, `corrected_line?`, `note` (two sentences: what the full context
>   showed, and why the score is what it is).

## Confirm the line number with bash (mandatory)

LLMs hallucinate line numbers. For every kept finding, confirm the location with the
shared helper rather than eyeballing:

```bash
~/.config/opencode/skills/open-address-comments/bin/confirm-line.sh <review-root>/<path> '<shortest unique substring of the quoted code>'
```

- Prints the real line → use it as the authoritative `line`.
- `NO_MATCH` (exit 1) → the quoted code isn't there ⇒ treat as **refuted** (for a
  removed-line finding, grep the diff's old-side context in the saved diff instead).
- A different line than claimed ⇒ `needs-adjustment`, set the corrected line.

## High-stakes: second inverted refuter + recorded dispute

For any `Critical` or high-certainty `security` finding, run a **second** independent
agent with the inverted charter: *"Try to REFUTE this finding. Default to `real: false`
if uncertain."* Then:

- Both agree it's real → keep, at the lower of the two certainties.
- **They disagree → record it as a `dispute`**, not a silent drop or keep. Surface it to
  the user as "one pass confirmed, one refuted — your call," with both one-line reasons.
  High-stakes calls must not rest on a single uncorroborated agent.

## Applying verdicts (main agent)

- `refuted` → **drop** the finding.
- `needs-adjustment` → apply the corrections (line/quote fix; set the corrected
  certainty).
- `confirmed` → keep with the verifier's certainty.
- After certainties are set, the main agent applies the `< 60 → frame as a question`
  rule from `finding-taxonomy.md` (blind — the verifiers never saw the cutoff).

Log **one line** so the filtering is visible, e.g.:
`Verification: 11 findings → 8 kept, 2 dropped (refuted), 1 adjusted (line fix), 1 dispute.`

## Coverage-gap pass (large-diff mode only)

When the skill's sizing triggered **large mode** (`size_tier: large`), add one more fresh
agent after the refutation pass — the mirror image of refutation, hunting **false
negatives** not false positives. Give it the files and checklist categories (from
`review-checklist.md`) that received **zero** findings across every reviewer agent, plus
the diff and the review root. It re-examines those zero-finding areas with the same
probe-first, `confirm-line.sh`-checked discipline. Anything it produces is a **new**
finding — confirm its line, then fold it into the pool for triage and numbering. Skip
this pass outside large mode.
