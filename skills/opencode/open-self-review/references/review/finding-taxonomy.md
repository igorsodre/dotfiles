# Finding taxonomy (shared)

The **shared vocabulary** for a review finding — severity, category, certainty, impact,
and the rules every finding obeys. Skills cite this file for the meaning of the fields;
each skill's own `finding-format.md` owns only the **presentation shape** (how a finding
is rendered — a note-to-self paragraph vs. a PR comment with Evidence/Suggested-fix).

## Fields

- **`file: <path> line <n>`** — repo-relative path and the line in the **new**
  (post-change) file. For a comment about a removed line, note it targets the old file.
- **`F<k>`** — the finding's label. Agents may use provisional labels; the main agent
  assigns the final sequential `1..N` after verification and triage.
- **Severity** — one of:
  - `Critical` — data loss, security hole, crash, or broken core behavior. Must fix.
  - `Important` — real bug, meaningful perf/security/permission issue, or a design
    problem that will bite. Should fix.
  - `Minor` — nit, style, small cleanup, or optional improvement.
- **category** — one of: `bug`, `performance`, `security`, `design` (frontend design
  conventions / architecture), `refactor`, `redundancy`, `test-coverage`, `spec-gap`,
  `clarification` (a question for the author, not a defect).
  - **`spec-gap`** — a requirement the spec asked for that is **missing or partial**.
    Defaults to `Important` severity, so triage never caps it and it sorts above every
    `Minor` — a missing requirement must not end up buried under style findings. Still
    droppable by a triage score below 4 if the missing piece is genuinely trivial. Quote
    the spec line as evidence. Produced by Lens 2 of `obligations.md`.
    **This does not reverse the no-scope-creep rule.** They point opposite directions:
    `spec-gap` flags a requirement that is *missing*; `review-checklist.md` forbids
    flagging behaviour that is *extra*. A change doing more than its ticket is still
    expected and still not a finding.
- **certainty** — `0-100`: how confident the finding is **real** after a full-context
  look. See the rubric and the two hard rules below.
- **impact** — `low` | `medium` | `high`: blast radius if the finding is real and left
  unfixed. **Frequency lives here** — how often the bad path is actually taken is part of
  blast radius, never part of certainty.

## Certainty ≠ impact (keep them separate)

They answer different questions. **Certainty = "is it real?"** **Impact = "how bad if
real?"** A certain nit stays a nit (high certainty, low impact); a plausible severe bug
stays visible without pretending it's confirmed (low certainty, high impact). Never let
one collapse into the other.

### Certainty rubric — anchored on evidence, not frequency

Certainty answers **how the finding was established**, which is observable and auditable. It
must never encode how *often* the bug fires — that is `impact`. Anchoring certainty on
frequency marks a rare-path bug as less certain than a common one when both are equally
real, which systematically under-scores races, error paths and edge cases: the findings
hardest to establish and most worth surfacing.

| Score | Evidence class |
|------:|---------|
| 0   | **refuted** — doesn't hold up, or pre-existing / not introduced by this change |
| 25  | **reasoned only** — plausible from reading the diff; nothing checked against the real code |
| 50  | **read + traced** — verified by reading the full file in context and tracing callers |
| 75  | **probed** — a probe script reproduced it |
| 100 | **probed + survived** — reproduced, callers traced, and no counter-explanation survived the refuter |

**The class sets the band; the number fine-tunes within it.**

| Evidence class | Band |
|---|---|
| reasoned only | `0-44` |
| read + traced | `45-74` |
| probed | `75-99` |
| probed + survived | `100` |

The verifier reports the class alongside the number, so a score is a consequence of what was
actually done rather than a feeling. A finding that was only *reasoned* therefore cannot
exceed 44 — and 45 is where the gates below begin.

### Two hard rules for certainty

1. **The verifier assigns it, not the finder.** A finder proposes an issue; the
   Step-5/6.5 adversarial verifier (see `verification.md`) sets the authoritative
   certainty from a full-context look. A finder's own confidence never becomes the
   posted number.
2. **Score blind — never tell a scoring agent the threshold.** Judges score *to* a gate
   they're told about (measured: a large share of scores land exactly on the gate
   value). Verifiers return a raw `0-100`; the main agent applies any threshold
   afterward.

## Certainty gates

Applied by the **main agent**, never told to a scoring agent (see blind scoring above):

- **`< 45` → dropped.** Below 45 means the finding was never verified against the real
  code — reasoned only. We probe and refute hard, so a claim that survives all that and
  still can't be substantiated is most likely not real. **Exceptions:** `Critical` and
  `security` findings are never dropped this way; they surface as questions with their low
  certainty stated plainly, because missing a real security hole costs far more than
  showing a doubtful one. `Important` gets no exception.
- **`45-59` → framed as a question** (below).
- **`>= 60` → stated as a finding.**

Log every certainty drop — no silent caps.

## Low certainty → frame as a question (`< 60`)

A finding whose final certainty is **below 60** is not confident enough to assert as a
defect. Render it as a **question to the PR owner** — "I might be missing something, but
does `X` hold when `Y`? If so, …" — inviting them to confirm or wave it off, rather than
a flat "this is broken." Keep the underlying evidence; just change the stance from claim
to question. Phrasing lives in `voice.md`. The `< 60` cutoff is applied by the main
agent (blind scoring above), not by the verifier.

## Rules

- One finding per issue. No bundling unrelated problems into one entry.
  - **One documented exception:** the smell roundup in `smells.md` merges every
    smell-baseline item into a single entry with no Evidence block. That is deliberate —
    individually they are `Minor` and would be crushed by triage's cap — and it applies to
    smell-baseline items only. Nothing else may be bundled.
- The claim must quote code that **actually exists** in the diff or working tree — never
  paraphrase from memory. This is exactly what `verification.md` checks.
- `clarification` items are legitimate findings and get their own numbers.
- Default ranking: **severity → certainty → impact** (a skill may add tie-breakers).
