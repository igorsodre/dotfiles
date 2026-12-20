# Materiality triage (shared)

Runs after adversarial verification and before findings are numbered and shown. A
**real, verified** finding still isn't automatically worth surfacing — this pass asks
whether it's worth the reader's attention on *this* change, and caps how many low-value
`Minor` findings ever reach the presented list.

This is a **downstream filter**, not a generation-time gag: review agents keep reporting
everything real; triage is where materiality gets decided (mirrors the "score every
suggestion, then drop/cap" self-reflection pass) — asking agents to under-report at
generation time risks losing real bugs too.

**Bar wording is per-skill:** for a PR review, "would a competent senior reviewer
actually **post** this exact comment on this PR?"; for a self-review, "would I actually
**act on or mention** this on my own branch?" Same mechanics, different verb.

## How to run it

- Small set of survivors (roughly ≤6): the **main agent scores them directly**.
- Larger set: spawn a **dedicated triage agent** (fresh context, didn't produce the
  findings), mirroring `verification.md`'s scaling.
- Give the scorer each surviving finding (verbatim, with its severity/certainty/impact)
  and the change's **size tier** (`tiny`/`normal`/`large`, from `review-scope.sh`) —
  materiality is relative to size: a nit that's fine on a 500-line refactor may not be
  worth raising on a 5-line fix, and vice-versa.

## Scoring instructions (give verbatim)

> Score this finding **0-10**: is it worth surfacing on this change, given its size?
> Consider:
> - Is this the kind of thing worth a reader's time to act on, or true-but-not-worth-it?
> - Does it scale with the size tier — a nit reasonable on a large refactor may not be
>   worth it on a tiny fix (and a small issue on a tiny, high-scrutiny change may still
>   matter)?
> - `Critical` and `Important` findings should almost always score high — this gate is
>   mainly about `Minor` findings and anything low-certainty/low-impact regardless of
>   label.
> Return `{finding_id, score, reason}`.

## Applying scores

Apply these in order. There is no `Minor` cap — see **The optional roundup** below for why
it was removed.

- **Certainty gate:** drop any finding with `certainty < 45`. Below 45 means it was never
  verified against the real code (see `finding-taxonomy.md`'s evidence bands). **Exempt:**
  `Critical` and `security` findings, which instead surface as questions with their low
  certainty stated — missing a real security hole costs far more than showing a doubtful
  one. `Important` gets no exemption.
- **Materiality threshold:** drop any finding scoring **below 4/10**, regardless of severity.
- **Route what survives:**
  - `certainty >= 60` **and** severity `Minor` → the **optional roundup**.
  - `certainty 45-59` → an individual **question** (per `voice.md`), whatever the severity.
    A question wants an answer and must never be filed under "safe to ignore".
  - everything else → a normal numbered finding.
- Dropped findings get no number and are not shown — gone, same as a `refuted` finding, and
  still counted in the skill's **Coverage notes**. No silent caps.

`spec-gap` defaults to `Important`, so it is never routed to the roundup, though it remains
droppable by score.

## The optional roundup

**One comment carrying everything that is real but not worth blocking a merge**: smells (see
`smells.md`) and high-certainty `Minor` findings, together.

`Minor` findings used to be hard-capped at 3, with the rest discarded. That cap existed to
stop a wall of inline comments — it limited *comment count*. A roundup is a single comment
however many lines it carries, so the cap stopped earning its keep, and dropping real
findings to satisfy it was pure loss. **There is no cap on roundup length**; the
materiality threshold above is what keeps it honest.

Format — one line per item, no Evidence block, no Suggested-fix section:

```
**Minor / optional — safe to merge as-is.** A few things worth knowing, none blocking:

- `api/orders.ts:142` — possible Feature Envy: move `calcTotal` onto `Order`.
- `web/Cart.tsx:31` — `formatPrice` is called twice per render; hoist it.
```

This is a **documented exception** to `finding-taxonomy.md`'s "one finding per issue" rule
and to its Evidence requirement. It applies to roundup members only.

Placement is per-skill: `review-pr` presents it as the final numbered item and posts it, if
selected, as a single **general** (never inline) comment; `self-review` prints it as a chat
section after the numbered findings. If nothing routes to it, print nothing at all.

Log **one line**, matching verification's style, accounting for every finding that didn't
reach the numbered list:
`Triage: 12 findings → 5 shown + 4 in roundup (2 dropped by certainty < 45, 1 by score < 4).`

Applying these rules by hand across four outcomes is error-prone, and the failure mode is
silently losing a real finding. **Use `~/.config/opencode/skills/open-self-review/bin/triage-apply.py`**: feed it the scored
findings as JSON and it returns the routing plus this log line.

```bash
echo '[{"id":"F1","severity":"Minor","certainty":72,"score":6,"category":"refactor"}, …]' \
  | ~/.config/opencode/skills/open-self-review/bin/triage-apply.py
```
