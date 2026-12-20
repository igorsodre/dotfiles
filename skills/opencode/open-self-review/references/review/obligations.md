# Obligations scan (shared) — what's *missing*, structurally and against the spec

Every other reviewer agent reads the diff and reasons about what **did** change. This agent
is the mirror image: it hunts for what **isn't there**, through two independent lenses.

- **Lens 1 — structural obligations:** files that should have changed alongside this one
  and didn't.
- **Lens 2 — requirement coverage:** requirements the spec asked for that the change
  missed.

**Run them as two separate questions with two separate outputs.** They are both "what's
missing?" asked from different sides, and an agent given them as one blurred instruction
will average them and do neither well. Answer Lens 1 fully, then answer Lens 2 fully.

Run as one extra agent alongside the finders (self-review Step 3, review-pr Step 5), or
fold it into an existing finder on a tiny diff.

---

## Lens 1 — structural obligations

A file that *should* have been updated alongside this change — and wasn't — is invisible to
a diff-only reading. This is a distinctive source of real, high-value findings (a doc table
left stale, a feature flag never registered, an e2e suite never extended).

### How to run it

1. **Read the change *shape*, not the line detail:**
   ```bash
   git -C <review-root> diff --name-status <merge-base>   # A/M/D per file
   ```
   (Use the base/merge-base already computed by `review-scope.sh`.)
2. **Map each change shape to its obligations.** Treat the repo's own `CLAUDE.md` /
   `AGENTS.md` / contributing docs as the **authoritative checklist** — they encode what
   this project expects to travel together. Common obligations:

   | Change shape | Obligation to check exists |
   |---|---|
   | New public route / endpoint | request/response validation, auth check, and an e2e or integration test |
   | New shared lib / module / package | an entry in the architecture/docs index the repo maintains; exports wired into the barrel/index |
   | New feature behind a flag | the flag **registered with a safe default** (usually off), per the repo's flag convention |
   | New user-facing feature | analytics/telemetry hooks the repo expects; a doc/changelog entry if the repo keeps one |
   | Changed public DTO / contract / migration | consumers updated; a migration counterpart; a version bump if the repo versions it |
   | New config / env var | documented in the config reference / `.env.example` the repo keeps |
   | Bug fix | a regression test that would have caught it |

3. **Honor self-granted exemptions.** Don't manufacture obligations. A bug fix, a
   UI-only tweak, a dependency bump, or a change the PR/ticket explicitly scopes out does
   **not** owe the full table. If the repo has no such convention (no flag system, no
   architecture index), there's no obligation to invent one.

---

## Lens 2 — requirement coverage

Ask the question no other agent asks: **did the change actually do what was asked?** Every
other pass checks whether the code is correct, safe, and well-built — none checks whether
it is *complete*.

**Gate — run this lens only when a real spec source exists.** The spec source is whichever
of these the skill established (see `review-checklist.md`'s intent ladder): a PR
description, a ticket **with actual content**, or a spec file. Branch signals alone are
**not** a spec source: checking "requirements missing" against a branch called `fix-upload`
manufactures requirements that were never asked for.

When there's no real spec source, **skip this lens and say so** — the skill reports it in
its Coverage notes. A skipped lens stated plainly beats invented findings.

### How to run it

1. Read the spec source in full.
2. Enumerate what it actually asks for — the discrete requirements, not the prose.
3. For each, check the diff and the working tree: **implemented, partial, or missing?**
4. Report only `partial` and `missing`. Quote the spec line that asked for it.

**What this lens does not do:** it never flags behaviour in the change that the spec
*didn't* ask for. Doing more than the ticket is expected and normal here — see
`review-checklist.md`. This lens looks in one direction only.

---

## Output

Keep the two lenses' findings distinct; don't merge them into one list.

**Lens 1** — each genuine gap is a normal finding in the skill's `finding-format.md`,
category `test-coverage` (for a missing test) or `bug`/`design`/`clarification` as fits,
with the missing-file obligation named and the repo convention it comes from cited as
evidence.

**Lens 2** — each gap is a normal finding with category **`spec-gap`**, defaulting to
`Important` severity (see `finding-taxonomy.md`), quoting the spec line as evidence and
saying whether the requirement is missing outright or only partial.

**An empty result is the correct and common outcome** for both lenses — most changes carry
no unmet obligation, and most complete changes implement their spec. Do not pad.
