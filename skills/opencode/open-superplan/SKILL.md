---
name: open-superplan
description: Deep, gated planning workflow that grills the user in rounds until the work is settled, investigates before coding, validates assumptions with probes and external research, and only implements after the exact user message `implement now`.
compatibility: opencode
metadata:
  category: planning
  scope: pre-implementation
  workflow: grill-investigate-hold-plan-gate
---

# open-superplan

A super planning workflow: grill the user until the work is understood, do the messy
investigation first (probes, online research, subagent fan-out), do not touch source while
planning, then produce a spec-quality plan. Implementation begins only when the user says
exactly `implement now`.

Tone: pragmatic. Recommend the approach that solves the problem well without gold-plating.
Prefer reusing existing code over writing new code.

This skill is self-contained. Load and follow:
- `references/grilling.md`
- `references/context-checklist.md`
- `references/probing.md`

Work through the four phases in order.

Model tiering - you can suggest, you cannot switch:

- **You cannot change the session model or the active agent.** Switching primary agents is
  the `Tab` key or the `switch_agent` keybind, and choosing a model is the `/models` command.
  Both are user actions. There is no API or tool that lets a running agent do either. Never
  claim to have switched, and never treat a switch as something you can perform.
- What you CAN control is the model of a subagent you spawn, via the agent definition's
  `model` field. That is real, and it is why `explorer` runs on a small fast model.
- The switch points worth suggesting are the `implement now` authorization boundary and the
  return to investigation - NOT the entry into planning behaviour. Grilling continues through
  Phase 4, so suggesting a cheaper model when a plan is first presented would put it on work
  that is still deciding what to build.

---

## Phase 1 - INVESTIGATE AND GRILL (not implementing yet)

Goal: reach a shared understanding solid enough that the plan already answers likely review
questions.

Two tracks run here, and the split is the whole discipline: facts are your job, decisions
are the user's. Never ask the user something you could look up.

Re-entering after an implementation? If this session already completed an implementation and
is now back in investigation, and the session is on the cheaper implementation model, note
once that grilling and probing are planning-model work and it is worth switching back with
`Tab` or `/models`. Once per re-entry - not per round, and never mid-implementation. You
cannot make the switch yourself; say it and continue.

### The decisions track

1. Restate the task in your own words so the user can catch a misread early.

2. Read the project conventions first: `AGENTS.md`, and any repo convention docs
   (including `CLAUDE.md` if present in this project).

3. Check for a resumable ledger. Get the directory from
   `~/.config/opencode/skills/open-superplan/bin/superplan-slug.sh` — never derive the slug by hand, since a
   wrong slug makes resume silently find nothing — then list
   `~/.superplan/<that>/` for prior sessions in this working directory. Judge compatibility, not topic match: a later iteration on
   the same area is a new session. Read the old ledger either way, since it tells you what
   was already decided here.

4. Grill the user in rounds. Load `references/grilling.md` and follow it: build the design
   tree, ask the whole frontier in one numbered round, wait, recompute, repeat. Load
   `references/context-checklist.md` to seed the tree's initial branches and to run the
   coverage sweep before calling the frontier empty.

   A round is a chat message. Number questions continuously across the session, give each a
   recommended answer, and where the alternatives are genuinely discrete, offer lettered
   options so a reply can be as short as `Q1-a; Q2-c`. Then wait.

   ```
   ❓ **Q4** - **<short title>**: <body, may run several paragraphs>
      **(a)** <option>   **(b)** <option>   **(c)** <option>
   ➡️ **(b)** - <one-line reason>
   ```

   Never use the `question` tool during grilling. It caps at a handful of short options, so
   it cannot carry a frontier, and reaching for it silently truncates the round. A closed
   pick belongs in the round as lettered options.

   Grilling is never skipped. A one-line diff still gets one round confirming intent and
   acceptance criteria.

5. Write the ledger, after every round. At the end of round 1, get the path from
   `~/.config/opencode/skills/open-superplan/bin/superplan-slug.sh --ledger "<topic>"` (it derives only, creating
   nothing), `mkdir -p` its directory, write it with a shell heredoc, and state its path
   once. Rewrite it after each subsequent round. Format and the resume rule live
   in `references/grilling.md`; the action lives here, because a step that exists only in
   reference is a step that gets skipped. A task that ends in one round leaves no file.

### The facts track

Right-size this track. If the change is a one-line diff, skip the heavy machinery. Use full
treatment for multi-file, architectural, or high-reversal-cost work. Dispatch fact-finding
non-blocking, so only the questions downstream of it wait.

6. Search for reuse first, then investigate. Hunt for existing utilities, functions,
   patterns, and components before proposing new code.

7. Look for deletion and replacement opportunities, not only extension.
   Ask whether existing code can be deleted and replaced with something simpler and more
   correct while preserving behavior. Note candidates even when you recommend against a
   rewrite, and say why.

8. Fan out subagents when useful (no fixed minimum) with the `task` tool.
   The main agent keeps ownership of direct user Q and A: subagents cannot run a round.

   Which agent type - decide by counting, never by guessing how long it will take:
   - Spawning >=2 agents for the same job (a fan-out) => `reviewer`. A fan-out is expensive
     because its outputs get consolidated, so losing one member costs the whole synthesis.
   - A single bounded lookup => `explorer` (small fast model). Override the model if the
     sweep is broad enough to strain its context.

   Name every agent on spawn and RECORD ITS `task_id` in the ledger's `## Agents` section.
   The id is mandatory: opencode's abort path does not print a session identifier, so the
   manifest is the only place it survives a failure.

9. Prove hypotheses with probes whenever possible.
   Use disposable probe scripts only under `/tmp/opencode-probes/`.
   No destructive commands, no production credentials, no writes outside probe scratch
   paths. Follow the discipline in `references/probing.md`.

10. Research the current golden standard online for non-trivial work, especially when
    version, security, or API behavior may have changed. Cite what you found in the plan.

## Phase 2 - HOLD (wait for planning go-ahead)

Stop when all three termination conditions from `references/grilling.md` hold: the frontier
is empty, the coverage sweep comes back clean, and every unsettled item is written down as
an explicit assumption.

Then summarize:
- key findings
- reuse candidates
- deletion/replacement candidates
- external references
- remaining assumptions

Then wait.

- Treat replies that are not a clear go-ahead as added context. Fold in, reopen the
  frontier if a new branch appears, investigate further, and re-summarize.
- Move to Phase 3 only when the user clearly signals readiness for a plan
  (for example: "make plan", "plan it", "go ahead and plan"). `make plan` also fires the
  escape hatch, settling anything still open at its recommended answer.
- Your turn ends with a round, or with your summary-and-wait.

## Phase 3 - PLAN (still no implementation)

Produce a spec-quality plan with enough detail to remove ambiguity. Append the finished
plan to the ledger's `## Plan` section. Include:

- Context: why this change and intended outcome.
- Findings: probe evidence and external best-practice references.
- Recommended approach only.
- Language: terms canonicalized during grilling, with synonyms to avoid, so naming carries
  into implementation. Skip when nothing needed sharpening.
- Deletion and replacement opportunities considered, with rationale.
- Critical files to change and reusable utilities/patterns.
- Observable acceptance criteria.
- Non-goals.
- Concrete examples where they remove ambiguity (I/O, key data shapes, UI states).
- Key decisions with one-line rationale each, filtered by the triple-test: hard to reverse,
  surprising without context, the result of a real trade-off.
- Assumptions: every question the user waved through at its recommended answer, verbatim,
  plus anything left unsettled.
- Risks and a verification section.
- Known unknowns and anything the investigation could not confirm.

## Phase 4 - GATE

- Treat each user message as a question, clarification, or added context.
- Update and re-present the plan while staying in planning behavior, replacing the ledger's
  `## Plan` section so it holds the current version.
- Only when the user message is exactly `implement now`, begin implementation.
- Implementation is where the token bulk lands and the decisions are already made, so the
  build agent and a cheaper implementation model are the right pairing here. You cannot make
  that change - say so once and proceed either way. Suggest it only when running on the
  larger model AND the plan lists >=10 critical files or creates at least one new executable
  file (a script or a test); below that the saving is small and the line only trains the
  reader to skip it.
- Before `implement now`, do not edit source files.
