# Adversarial verification of reviewer comments (anti-hallucination)

Runs as **Step 4**. The comments come from a reviewer — a teammate, or an LLM review a
teammate ran and posted. Before we spend effort fixing anything, confirm each open
comment describes a **real** issue and isn't a hallucination, a misread, or something
already handled. This is layer 3 of the check (after the reviewer's claim and the main
agent's build-context first pass).

## How to run it

- Spawn **fresh independent "refuting" subagents** — agents that did not write the
  first-pass assessment, so they can't just rubber-stamp it. Spawn **as many as
  warranted**: batch a few low-stakes comments per agent, one agent per tricky comment,
  and **≥2** independent refuters for high-stakes comments (security, data-loss,
  anything `Critical`).
- Give each refuter: the comment verbatim (its `file:line`, quoted code if any, the
  claim, and any **proposed fix**) + the repo root (the real working tree / cwd).

Apply the same full-context rigor as the shared
`~/.config/opencode/skills/open-address-comments/references/review/verification.md`: read the full source of the touched files
plus their callers/consumers, and **argue both sides** — try to refute the comment *and*
try to rescue it — before landing a verdict. The instructions below are the
comment-specific version of that method.

## Refuter instructions (give verbatim)

> Try to **refute** this reviewer comment, then try to **rescue** it — argue both sides
> before you decide. Assume it may be wrong — LLM and human reviewers both hallucinate,
> misread control flow, or flag things already handled. Don't stop at the quoted line:
> read the full source of the file and **trace the callers/consumers** of the affected
> symbol.
> **Probe, don't theorize (heavily encouraged).** Your strongest tool is running code:
> build and execute a throwaway probe (a one-off test / REPL snippet / minimal repro)
> to see whether the problem the comment describes actually happens, and search the web
> to check any library/API/CVE claim against the version in use. Prefer an empirical
> result over an argument. **Follow `~/.config/opencode/skills/open-address-comments/references/probing.md`** — especially:
> exercise the **real** code the comment points at, not a paraphrase; if the comment is
> about a race/async-ordering/timing path, **never** treat one clean run as proof it's a
> non-issue (force it, or stay uncertain); and if your probe doesn't reproduce, refute the
> comment only if the probe genuinely covered the condition — otherwise it's inconclusive.
> **This is the user's real working tree** — probes are disposable and strictly
> non-mutating (scratchpad or `.probe/` only; never modify tracked files,
> `git add`/commit/push/checkout/reset/stash, hit prod with real creds, or run destructive
> commands).
> 1. Open the cited `file:line`. Confirm the code the comment describes actually exists
>    and behaves as the comment claims (allow small line drift; correct the number).
> 2. Trace the real data/control flow — don't trust the comment's narrative. If the
>    problem can't actually occur (guarded elsewhere, impossible input, already
>    handled), the comment is refuted.
> 3. Re-check any library/API/framework claim (search the web against the version in
>    use). If unverifiable, treat that part as unproven.
> Default to **REFUTED / uncertain** when you cannot positively confirm a real problem.
> Return a verdict:
> - `CONFIRMED` — a real issue that should be addressed.
> - `REFUTED` — hallucination, misread, or non-issue (say exactly why).
> - `UNCLEAR` — plausibly real but you can't tell without info only the author has;
>   needs a clarification question.

**Line numbers are never trusted from the LLM.** Confirm the referenced location with the
shared helper, not by eyeballing:

```bash
~/.config/opencode/skills/open-address-comments/bin/confirm-line.sh <path> '<shortest unique substring of the code the comment refers to>'
```

If it prints `NO_MATCH` (exit 1), the code the comment describes isn't there → strong
signal for **REFUTED**. If it prints a different line than the comment claims, note the
corrected location.

## Evaluate any proposed solution (only for CONFIRMED comments)

A CONFIRMED issue does **not** mean the comment's suggested fix is the right one. When
the comment proposes a solution (LLM comments carry a "Suggested fix"; humans propose
too), judge it and tag one:
- **adopt** — the proposal is good; use it.
- **improve** — there's a simpler / cleaner / more complete / more correct approach.
- **replace** — the proposal is wrong or only treats the symptom (e.g. patches one
  instance when the whole **class** of the bug should be fixed).

Record the chosen approach and why it beats the proposal. The *issue* is what must be
fixed; the proposal is just one candidate.

## Output per comment

Return structured output: `{comment_id, verdict, corrected_line?, reasoning,
proposed_solution_assessment?: {tag: adopt|improve|replace, chosen_approach, why}}`.
Include the probe/search evidence in `reasoning`.

## Applying verdicts (main agent)

- `CONFIRMED` → goes to the fix plan (Step 6), using the chosen approach above.
- `REFUTED` → no code change; the reply will explain why (Step 7).
- `UNCLEAR` → no code change; the reply will ask a clarification question (Step 7).
- High-stakes comment without ≥2 CONFIRMED votes → treat as UNCLEAR (ask) rather than
  silently fixing or dropping.

Log **one line** so the filtering is visible, e.g.:
`Comments: 7 open → 3 confirmed, 3 refuted, 1 unclear (+2 skipped as already addressed).`
