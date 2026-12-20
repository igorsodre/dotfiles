---
name: open-make-pull-request-description
description: Generates a copy-paste-ready PR description from the diff against the base branch. Read-only - prints to the terminal, never commits or opens a PR.
compatibility: opencode
metadata:
  category: git
  scope: current-working-branch
  workflow: diff-understand-compose-print
---

# open-make-pull-request-description

Produce a Pull Request description — **title + short summary + list of key changes** —
from the diff between the current branch and its base, plus anything relevant from the
current session. The output is meant to be copied straight out of the terminal, so
formatting rules matter as much as content.

**Optional input:** any extra free text the user passes is *added context*, not a
replacement for the diff. Use it to steer the title, emphasis, framing, or to include
facts the diff can't show (a Jira key, the "why", a known caveat, reviewer notes).
Session context (what was built/changed in this conversation) is always folded in when
relevant.

Read-only: never commit, push, or open a PR. Just print the description.

---

## Step 1 — Build the diff against the correct base

Run the shared scope script — it fetches origin, detects the base, computes the merge-base,
saves the diff, and lists untracked files, all deterministically:

```bash
~/.config/opencode/skills/open-make-pull-request-description/bin/review-scope.sh    # --base <ref> to override; --dir <path> if not cwd
```

It prints JSON: `{base, merge_base, diff_path, lines_changed, files_changed, size_tier, untracked}`.
Use `base` and `merge_base` as given — the script owns base detection (remote `HEAD` first,
then `main`/`master`/`develop`), so this skill and the review skills cannot disagree about
what the change is compared against.

- `diff_path` is the saved diff — the primary source of truth for what changed.
- `untracked` are new files `git diff` will not show; include them in the change list.
- One thing the script does not emit, because only this skill needs it — the commit
  narrative: `git log "<merge_base>"..HEAD --pretty=format:'%s%n%b'`. Commit subjects and
  bodies are a strong signal for intent and grouping.
- If the diff is empty and `untracked` is empty, tell the user there is nothing to describe
  and stop.

## Step 2 — Understand the change

- Read the diff, commit messages, session context, and any user-supplied text together.
  The diff is *what* changed; commits + session + user text explain *why*.
- Group related changes into a small number of themes (feature, refactor, fix, tests,
  infra, docs). Each theme becomes one key-change bullet — don't enumerate every file.
- If the repo has a PR template (`.github/PULL_REQUEST_TEMPLATE.md`, `.github/`,
  `docs/`, or a Bitbucket `default-reviewers`/template), skim it and mirror its section
  headings where it makes sense. Otherwise use the default shape in Step 3.
- Don't invent things the diff doesn't support. If intent is genuinely unclear and no
  context resolves it, ask **one** brief clarifying question rather than guessing.

## Step 3 — Compose the description

Default shape (adapt headings to a repo template if one exists):

- **Title** — one line, imperative mood, concise (e.g. "Add retry logic to the upload
  queue"). Prefix with a Jira key or conventional-commit type only if the repo/user
  convention calls for it.
- **Summary** — 1–3 sentences on what this PR does and why. High signal, no fluff.
- **Key changes** — a bulleted list, each bullet a meaningful theme with enough detail
  to be useful to a reviewer.

## Step 4 — Output rules (critical for copy-paste)

These two rules exist so the user can paste the result without hand-fixing it:

1. **Wrap the entire description in a fenced code block** (```` ```markdown ````). The
   terminal renders Claude's markdown, which would turn `#` into styled headings and `-`
   into rendered bullets — the *literal* `#` and `-` characters would disappear. A code
   fence makes the terminal show the raw markdown verbatim, so what's copied is exactly
   what gets pasted into the PR.
2. **No line breaks in the middle of a paragraph.** Each paragraph (title, each summary
   sentence-group, each bullet) must sit on a **single physical line** — do not hard-wrap
   at ~80 columns. Hard wraps paste as stray newlines the user then has to delete. Blank
   lines *between* blocks are fine; wraps *within* a block are not.

Print only the fenced block as the deliverable (a one-line note before it is fine). Do
not also print a rendered/unfenced copy — one clean, copyable block.
