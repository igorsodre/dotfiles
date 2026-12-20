# Probing discipline

A probe is a throwaway script you write and run to confirm or refute a claim about code,
instead of reasoning about it in your head. Prefer empirical results over argument.

The six rules below are conditional, not ceremony - they apply when a claim can actually
be checked by running something.

## The rules

1. Exercise the real code, not a re-implementation.
   Import and call the real function/module, or hit the real endpoint/CLI. Do not test a
   paraphrase of logic copied into the probe.

2. Red before green, with an explicit oracle.
   State expected vs actual up front. For bug claims, make sure the probe fails on the
   current code before trusting it as evidence.

3. Non-determinism: one run does not settle it.
   For races, timing, and flaky behavior, force the condition (stress loops, seeded inputs,
   deliberate interleavings). If you cannot force it, say so and lower certainty.

4. Minimize the reproducer.
   Reduce to the smallest input/steps that still trigger the issue.

5. Attribute to the change (differential).
   Where feasible, compare behavior with and without the change path.

6. Coverage-qualify negative results.
   If a probe does not reproduce, state what it did and did not exercise.
   Non-repro can be inconclusive if relevant paths were not covered.

## Guardrails

Probes are disposable and strictly non-mutating:

- Write probes only to `/tmp/opencode-probes/` or a temporary scratch path.
- Never modify tracked project files via probes.
- Never `git add`, commit, push, checkout, reset, or stash as part of probing.
- Never hit production or external systems with real credentials.
- Clean up probes when done, and cite what you ran plus observed results.
