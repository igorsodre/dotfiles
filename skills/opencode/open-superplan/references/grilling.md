# Grilling - the protocol

Phase 1 loads this. Grilling is how open-superplan reaches a shared understanding of the
work before any plan exists: interview the user in rounds until the frontier is empty.

## The tree

Model the work as a design tree: every decision branches into the decisions that hang off
it. The frontier is every decision whose prerequisites are already settled, meaning the
questions answerable now, without guessing at an answer you have not heard yet.

A question whose answer depends on another question still open in this round belongs to a
later round. Asking it now forces the user to answer twice.

## Rounds

Ask the whole frontier in one round, then wait. Each round of answers reshapes the tree:
settled decisions push the frontier outward and unblock what depended on them. Recompute
the frontier and ask the next round.

Number questions continuously across the session. Round 2 starts at Q4 if round 1 ended at
Q3, so a number is unambiguous in the ledger and in the user's replies.

Give every question a recommended answer. It lets the user wave through what you got right
and spend attention on what you got wrong.

Delivery is Phase 1 step 4; that step owns the round's shape and the rule that a round is
always a chat message. This section owns what goes inside a question.

## Lettered options

Where a decision has genuinely discrete alternatives, label them `(a) (b) (c)` and point the
recommendation at one. This fixes an asymmetry: without letters, agreeing costs four words
and disagreeing costs a composed sentence per question, which quietly biases the user toward
whatever you recommended. Letters make dissent cost one character.

```
❓ **Q4** - **Sync strategy**: <body>
   **(a)** copy what's identical   **(b)** explicit adapted list   **(c)** report only
➡️ **(b)** - an implicit list silently changes meaning the first time someone edits a file.
```

Four rules bind it:

- Only when the alternatives are real: discrete, mutually exclusive, and ones you would
  actually build. Architectural forks qualify; "how should this feel?" does not.
- Never manufacture options. A padded `(c)` is worse than no letters, because it makes an
  open question look closed. If you cannot name three honest alternatives, name two, or none.
- Open questions stay open. "Which account holds these sheets?" has no menu.
- Say once per round that off-menu answers are welcome. Your model of the answer space is
  exactly what grilling exists to correct; the best answers are often ones you did not list.

## Two tracks

Facts are your job. Decisions are the user's.

- Facts track: anything discoverable, such as the filesystem, the code, library and API
  behavior, versions, documentation, or what a probe returns. Find these yourself with the
  `task` tool, probes, and online research. Never ask the user for one.
- Decisions track: intent, priorities, trade-offs, what "done" means, what is out of scope.
  Only the user can settle these. Put each to them and wait.

Dispatch fact-finding non-blocking. A running exploration is an unsettled prerequisite, so
only the questions downstream of it wait. Ask the rest of the frontier now and fold the
finding in when it lands.

## Four sharpeners

Apply these throughout, not as a separate step:

- Sharpen fuzzy terms. When the user reaches for a vague or overloaded word, propose a
  precise canonical one and get a ruling. Example: "You are saying 'account'. Do you mean
  the Customer or the User? Those are different things." Settled terms become the plan's
  Language section.
- Cross-reference claims against the code. When the user states how something works, check
  whether the code agrees, and surface contradictions instead of planning on a wrong
  premise. Example: "The code cancels whole Orders, but you said partial cancellation
  happens. Which is right?"
- Invent concrete scenarios. Stress-test relationships with specific cases that probe the
  boundary between two concepts and force precision. This beats asking "any edge cases?".
- Apply the triple-test to decisions. A decision earns a stated rationale in the plan when
  it is hard to reverse, surprising without context, and the result of a real trade-off.
  All three, or leave it out. That filter keeps the plan's Key Decisions section worth
  reading.

## Escape hatch

Any message that clearly means "go with your recommendations", and `make plan` itself,
settles every open question at its recommended answer and moves on. Match it semantically,
in the user's own words, like the Phase 2 gate.

Carry every question settled that way into the plan's Assumptions, verbatim. A default the
user waved through is still a decision they did not make.

## Termination

Grilling is done when all three hold:

1. The frontier is empty. Every branch of the tree has been visited.
2. The coverage sweep comes back clean. Re-run `references/context-checklist.md` against
   the tree and account for every dimension it names, including ones the tree never grew.
3. Every unsettled item is written down as an explicit assumption.

Then summarize and wait for the Phase 2 go-ahead. Right-sizing governs the facts track,
meaning probes, subagents, and research. It never exempts grilling: a one-line diff still
gets one round confirming intent and acceptance criteria.

## The ledger

Writing it is Phase 1 step 5; that step owns the action and its timing. This section owns
the format and the resume rule.

`~/.superplan/<cwd-slug>/<YYYY-MM-DD>-<topic-slug>.md`. Derive the path with
`~/.config/opencode/skills/open-superplan/bin/superplan-slug.sh --ledger "<topic>"` rather than by hand — it owns
the slug rule (basename lowercased, non-alphanumeric runs collapsed to `-`), and a
hand-derived slug that differs by one character makes resume find nothing. Write the file
with a shell heredoc.

```md
# <topic>

## Settled
- Q1 <question> -> <answer>

## Open frontier
- Q4 <question>

## Assumptions (unsettled / auto-settled)
- <assumption>

## Facts found
- <fact> - <source: file path, URL, or probe result>

## Plan
<replaced wholesale each time the plan is presented or re-presented>
```

This ledger is shared with the Claude Code `superplan` skill, which reads and writes the
same path and format. A session grilled in one tool can be resumed in the other. Keep the
five headings stable: a one-sided format change breaks cross-tool resume.

Ledgers live outside every git repo, deliberately. They are the user's private per-session
record, not project source.

## Resume

On start, look for a ledger for this cwd. Judge compatibility, not topic match. The same
area of a system gets extended, then improved, then improved again, and a later iteration
is a new session, not a continuation.

When you start fresh, still read the old ledger for context. It supplies a question you
could not otherwise think to ask: "Last time you decided X here. Does this ask change
that?" When compatibility is genuinely ambiguous, ask.

---

Protocol adapted from https://github.com/mattpocock/skills (`grilling` and
`domain-modeling`, MIT).
