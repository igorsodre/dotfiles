# Probing discipline (shared)

A **probe** is a throwaway script you write and run to confirm or refute a claim about the
code, instead of reasoning about it in your head. Prefer an empirical result over an
argument — a claim you *could* have probed but didn't should carry lower confidence. This
file is the shared discipline for doing it well; it's cited by the review skills (finders,
verifiers, fix re-verification) and by superplan's investigation.

The six rules below are **conditional, not ceremony** — they apply when a finding's
soundness can actually be checked by running something. A one-line typo doesn't need a
probe; a claimed race, off-by-one, contract break, or "this throws on empty input" does.

## The rules

**1. Exercise the *real* code, not a re-implementation.** Import and call the actual
function/module under test, or hit the real endpoint/CLI — never paste a paraphrase of the
logic into the probe and test *that*. A bug reproduced only in your own restatement proves
nothing about the code under review (this is the single most common false-confirmation).
Ground the probe in real artifacts: the real file, the real import, the installed
dependency version.

**2. Red-before-green, with an explicit oracle.** State the expected-vs-actual up front
(the assertion the probe checks) — a probe with no clear oracle proves nothing. Then make
sure the probe actually **fails on the current code**: a probe meant to demonstrate a bug
that *passes* on the unfixed code is either wrong or doesn't exercise the defect. Only a
probe that goes red on the current code is evidence the bug is real.

**3. Non-determinism: a single run doesn't settle it.** For races, async ordering, timing,
and flaky behavior, one run proves little in *either* direction — **absence of reproduction
≠ absence of the bug.** Force the condition instead: many iterations / a stress loop, fake
or advanced timers, a seeded RNG, or deliberately interleaved awaits. If you genuinely
can't force it, say so — mark the finding *reasoned, not reproduced* and lower its
certainty. **Never treat one clean run as a refutation of a non-deterministic finding.**

**4. Minimize the reproducer.** Reduce to the smallest input/steps that still trigger it.
Reduction isn't just tidiness — it frequently relocates the root cause and reveals the bug
isn't where you first thought, which stops you confirming the wrong thing.

**5. Attribute it to the change (differential).** Where feasible, run the probe both with
and without the change (base vs head, or toggling the new code path) so you're confirming
*this change* caused the symptom, not a pre-existing condition. A symptom present on both
sides isn't this PR's bug.

**6. Coverage-qualify a negative result.** When a probe *doesn't* reproduce, state what it
did and did **not** exercise. A non-repro only refutes the finding if the probe genuinely
covered the claimed condition; otherwise the result is *inconclusive*, not a refutation —
don't drop a finding on a probe that never reached the relevant path.

## Guardrails (always)

Probes run in the user's real working tree or a shared clone — they are disposable and
**strictly non-mutating**:

- Write them only to the scratchpad or a `.probe/` dir. Never modify tracked files.
- Never `git add`/commit/push/checkout/reset/stash or otherwise change branch/repo state.
- Never hit production or external systems with real credentials; no destructive commands.
- Clean up when done. Cite what you ran and the observed result (and any source/version)
  in the finding's evidence.
