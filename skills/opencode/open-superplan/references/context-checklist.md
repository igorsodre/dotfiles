# Coverage sweep - the dimensions the tree must account for

Grilling builds a design tree from the request itself, which goes deep but only grows
branches you thought to grow. This file is the check against that: a fixed set of
dimensions a plan usually needs, used twice.

Seed. At the start of Phase 1, read these to grow the tree's initial branches.

Sweep. Before declaring the frontier empty, walk this list against the tree and account for
every dimension: settled, deliberately out of scope, or genuinely not applicable. A
dimension the tree never touched is either a real non-issue or an unvisited branch, and the
difference matters. Say which. Anything left unaccounted for goes into the plan's
Assumptions rather than passing silently.

Skip asking about anything already clear from the request, the code, or the project's
convention docs (`AGENTS.md`, and `CLAUDE.md` if present). The sweep is about coverage, not
about generating questions for their own sake. These dimensions mirror what a strong review
scrutinizes after code is written, so accounting for them early makes the plan stronger
before implementation starts.

## The dimensions

1. Intent and acceptance criteria - What is the desired outcome, and what does "done"
   look like (observable and testable)? Is there a ticket? What is explicitly out of scope?

2. Scope and blast radius - Which modules or areas are in play? Anything that must not
   change? Are target files known, or should open-superplan discover them?

3. Reuse - Are there existing utilities, patterns, or components to build on rather than
   writing new ones?

4. Edge cases and failure modes - Which inputs and states matter: empty, very large,
   concurrent, unicode, timezone, permission denied, network failure? What is expected
   error-handling behavior?

5. Security and permissioning - Any authz/authn boundaries, tenant/workspace isolation,
   secret handling, or untrusted input involved?

6. Tests - What level of testing is expected, which behaviors must be covered, and which
   existing test patterns/frameworks should be followed?

7. Conventions and design (especially frontend) - Which UI library + theme tokens,
   feature-flag / analytics conventions, and which existing screens should this match?

8. Constraints and non-functionals - Performance, backward compatibility, data migration,
   rollout/feature-flag needs? Exact stack and versions (feeds online research).

9. Verification - How will the change be checked end-to-end once built? A dimension that
   hides easily, because the tree rarely grows it on its own: it is about the work after
   the work.

Round delivery lives in Phase 1 step 4 and question content in `grilling.md`. This file
decides what must be covered, not how to ask.
