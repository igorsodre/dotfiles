# Smell baseline (shared) — structural nits, reported as one roundup

Given to the **smell agent** only. Not part of `review-checklist.md`: that file goes
verbatim to every agent, and ten structural smells in a security specialist's prompt is
exactly the attention dilution large-PR mode exists to prevent.

A **smell** is a named structural heuristic. Naming one is worth more than sensing one —
"possible Feature Envy, move the method onto the data it envies" is actionable where "this
feels off" is not.

## Two binding rules

1. **The repo overrides.** A documented repo standard always wins. Where the repo endorses
   something the baseline would flag, suppress the smell — say nothing.
2. **Always a judgement call.** Every entry is a labelled heuristic ("possible Data
   Clumps"), never a hard violation. Never phrase one as a rule breach.

And one precedence rule: **`review-checklist.md`'s hard-skips stay authoritative.** Anything
a linter or type-checker catches, pre-existing code the author didn't touch, generated or
vendored files, style nits — all still suppressed here. When a hard-skip and a smell
disagree, the hard-skip wins.

Two smells are deliberately **absent** from this list because the checklist already rules on
them more sharply: *Duplicated Code* (it requires ≥60% overlap **and** a real seam to
extract to) and *Speculative Generality* (it says wait for the third copy). Use those rules,
not a second opinion.

## The baseline

Each reads *what it is* → *how to fix*. Match against the diff.

- **Mysterious Name** — a function, variable, or type whose name doesn't reveal what it does
  or holds. → rename it; if no honest name comes, the design's murky.
- **Feature Envy** — a method that reaches into another object's data more than its own. →
  move the method onto the data it envies.
- **Data Clumps** — the same few fields or params keep travelling together (a type wanting
  to be born). → bundle them into one type, pass that.
- **Primitive Obsession** — a primitive or string standing in for a domain concept that
  deserves its own type. → give the concept its own small type.
- **Repeated Switches** — the same `switch`/`if`-cascade on the same type recurs across the
  change. → replace with polymorphism, or one map both sites share.
- **Shotgun Surgery** — one logical change forces scattered edits across many files in the
  diff. → gather what changes together into one module.
- **Divergent Change** — one file or module is edited for several unrelated reasons. →
  split so each module changes for one reason.
- **Message Chains** — long `a.b().c().d()` navigation the caller shouldn't depend on. →
  hide the walk behind one method on the first object.
- **Middle Man** — a class or function that mostly just delegates onward. → cut it, call the
  real target direct.
- **Refused Bequest** — a subclass or implementer that ignores or overrides most of what it
  inherits. → drop the inheritance, use composition.

## What does NOT belong in the roundup

The checklist's **"Deletion & replacement (heavily encouraged)"** rule produces `refactor`
findings that can be substantial — genuinely deleting a chunk of code and replacing it with
something simpler. Those stay **normal numbered findings**. Never move one into a section
headed "safe to merge as-is", or real recommendations quietly become optional.

The roundup carries smell-baseline items and nothing else.

## Output — feed the optional roundup

Smells do not become individual findings. They join the **optional roundup**, which
`triage.md` owns — its format, its placement, and the fact that it carries high-certainty
`Minor` findings alongside smells. Smells are one member of that category, not its
definition.

Emit each smell as one line, ready to drop into the roundup:

```
`path:line` — <Smell>: <fix in a few words>
```

Keep it short: no Evidence block, no Suggested-fix section, no explaining the smell — name
it and name the fix. If nothing is found, emit **nothing** — no section, no "no smells
found" line, per the checklist's no-filler rule.

## Pipeline

- **Confirm every line** with `~/.config/opencode/skills/open-self-review/bin/confirm-line.sh` before including it. A smell
  pointing at code that isn't there is still a hallucination.
- **Skip** the adversarial refuter pass in `verification.md` — a per-nit verifier agent is
  disproportionate. The line confirmation above is the anti-hallucination floor.
- **Keep** triage's drop-below-4, so weak smells die.
- **Exempt** from triage's `Minor` cap — that cap limits how many comments reach the
  reader, and this is one comment.

## When to run

Spawned as one dedicated agent alongside the finders, and **skipped entirely on the `tiny`
size tier** — where the skills already hold that extra passes manufacture low-value findings
on a small diff.
