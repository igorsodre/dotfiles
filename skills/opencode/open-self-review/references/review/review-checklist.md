# Review checklist (shared rubric + intent guardrails)

Give this file (verbatim) to each review agent. Review **pragmatically**: accept
good-enough solutions even if you'd have done it differently. Flag what is wrong, risky,
or clearly worse — not mere preference.

## Intent: what the change is *supposed* to do

Judge scope against these, highest precedence first (a skill uses whichever apply):

1. **PR description** (when reviewing a PR) — the primary, authoritative statement of
   scope. Often more complete and current than the ticket.
2. **Ticket** (if a key/link is available) — supplementary. A change doing **more** than
   its ticket describes is expected and normal — **do not** flag "out of scope" / "not
   in the ticket." Tickets are frequently thin or empty; then rely on the signals below.
3. **Spec file** — a spec/design doc in the repo matching the branch or feature, under
   `docs/`, `specs/`, or `.scratch/`. Often the most concrete statement of requirements
   when tickets are thin.
4. **Branch signals** — commit messages and branch name describe what the author set out
   to do. Primary intent source when there's no PR description, ticket, or spec file.
5. If intent is still unclear after the above + the diff, raise **one** `clarification`
   finding stating what's ambiguous — don't guess silently.

Whichever source applies becomes the **spec source** that Lens 2 of `obligations.md` checks
requirement coverage against. Note the asymmetry, which is deliberate: a requirement the
spec asked for and the change **missed** is a `spec-gap` finding; behaviour the change adds
**beyond** the ticket is not a finding at all (see rule 2 above).

An edge case the author has **explicitly** noted will be handled later is **not** a
finding.

## What to check

- **Correctness / complex logic** — does the non-trivial logic actually do what it
  intends? Trace the tricky paths. Off-by-one, null/undefined, async races, error
  handling, wrong assumptions.
- **Missing edge cases** — inputs/states not considered (empty, very large, concurrent,
  unicode, timezone, permission-denied, network failure). Skip any explicitly deferred.
- **Performance / efficiency** — N+1 or unbounded queries, blocking calls on hot paths,
  needless re-computation/re-fetching. Easy to miss because each piece looks fine in
  isolation and tests pass on tiny seeded data.
- **Partial-failure / transaction consistency** — for a multi-step mutation, does it
  leave consistent state if a step fails or it's retried partway? (Atomicity, distinct
  from ordering races.)
- **Bug fixes — broader class.** If a bug is fixed, is the fix too specific — does a
  **wider class** of the same bug still exist elsewhere? Prefer fixing the class when
  cheap.
- **Tests** — present, and *good* (assert real behavior, cover the edge cases, not just
  happy-path/snapshot noise)? Watch for over-mocking that would pass even if the real
  logic were wrong, and flaky timing/ordering/network assertions. Note meaningful
  missing coverage.
- **Naming** — only flag genuinely confusing or misleading names, not stylistic taste.
- **Deletion & replacement (heavily encouraged) — not just relocation.** For touched or
  adjacent code, ask: could this be **deleted outright and replaced** with something
  simpler/more correct — preserving the same observable behavior — rather than worked
  around or extended in place? The biggest wins often remove code. Flag it as a
  `refactor` finding even if a full rewrite is out of scope. Also flag plain redundancy
  that can be deduplicated.
- **Security** — injection, authz/authn gaps, secret handling, unsafe deserialization,
  SSRF, path traversal, unvalidated input, data leaked in logs/errors/responses.
- **Permissioning** — is the correct authorization check applied at endpoints,
  mutations, and cross-tenant/workspace/org boundaries?
- **API/contract breaking changes** — for a changed public endpoint, DTO, or shared-lib
  export, would this break an existing caller (removed/renamed field, changed type,
  newly-required param, tightened validation)? Trace callers across the whole tree, not
  the diff in isolation.
- **Resource leaks** — connections, streams, listeners, timers, subscriptions not closed
  on all exit paths, including error paths.
- **Idempotency / retry safety** — for a retryable/replayable operation (webhook, queue
  consumer, callback), does re-delivery or a client retry duplicate side effects?

## Frontend changes (if any)

Check against the project's design conventions:
- Correct **colors, fonts, spacing/sizing** — theme tokens, not hardcoded hex / magic px
  where tokens exist.
- Correct components from the **project UI library** (MUI v7 in agent-studio; the
  monks-ui set where applicable) rather than reinventing primitives.
- Accessibility basics, responsive behavior, consistency with existing screens.
- Honor the project's feature-flag / analytics conventions where they apply (see the
  repo's CLAUDE.md).

## Hard skips — noise suppression (do NOT report these)

An empty list is the **correct and common** result when nothing real is present. **Do
not pad.** Specifically skip:

- Anything a **linter or type-checker** already catches.
- **Pre-existing** issues on lines the author did not touch.
- Generated/vendored/lock files: `src/generated/`, `*.lock`, `pnpm-lock.yaml`, build
  output, machine-produced snapshots.
- **Duplication that isn't worth a shared util**: local helpers repeated within ~30 lines
  of each other; two-line repeated patterns; naming similarity without behavioral
  overlap. Only flag duplication when the overlap is substantial (roughly **≥60%** of the
  logic) *and* has a real seam to extract to.
- **Speculative future abstraction** ("when we add a third copy…") — wait for the third
  copy.
- Style / formatting / casing nits, and "this could be cleaner" with no concrete defect.

If a whole category yields nothing, say nothing about it — no filler.

## Scope, hygiene & probing

- Review the diff you were given plus any untracked new files listed for you; skip the
  hard-skip files above.
- **Prove your findings — heavily encouraged.** Build and run **probe scripts**
  (throwaway snippets / one-off tests / REPL) to reproduce a suspected bug, exercise an
  edge case, or validate behavior, and **search the web** for any version-specific
  library/framework/API/CVE claim. Whenever soundness can be checked by running
  something, run it. A finding you *could* have probed but didn't should carry a plainer
  hedge in its wording, not confident assertion. Cite what you ran/read (and the observed
  result / source + version) in the finding.
  **Probe well — follow `~/.config/opencode/skills/open-self-review/references/probing.md`.** For a finder, most important:
  exercise the **real** code, not a paraphrase of it; **minimize** the reproducer (the
  reduction often relocates the root cause); and if a probe *doesn't* reproduce, say what
  it did and didn't cover — a non-repro that never reached the path is inconclusive, not a
  clean bill of health.
- **Guardrails (real working tree or a shared clone, not a throwaway):** probes are
  disposable and **strictly non-mutating** — scratchpad or `.probe/` only; never modify
  tracked files, `git add`/commit/push/checkout/reset/stash, hit production with real
  credentials, or run destructive commands.

Return findings only in the shape from the skill's `finding-format.md`; the field
meanings are in `finding-taxonomy.md`.
