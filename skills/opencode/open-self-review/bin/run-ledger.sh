#!/usr/bin/env bash
# run-ledger.sh — derive the path of a skill run's crash-survivable ledger.
#
# A run ledger holds the MAIN agent's state for one skill run: which step it reached, which
# subagents it spawned (name, role, status, id), and the synthesis so far. Subagent work is
# already recoverable — the harness persists their transcripts and both Claude Code and
# opencode resume them with full history. What nothing else persists is the consolidation
# ACROSS them, which is the expensive thing to re-derive after an API limit kills a run.
#
# This script derives paths. It creates nothing and writes nothing — the caller writes the
# ledger with a heredoc, so a mis-derived key can't silently point at a file that then gets
# created in the wrong place.
#
# Usage:
#   run-ledger.sh --skill review-pr --target <pr-url|branch|path>
#       -> ~/.config/opencode/runs/<skill>--<key>.md
#   run-ledger.sh --list                 # every run, newest first
#   run-ledger.sh --list --stale <days>  # only those untouched for N+ days
#
# The key is derived so the SAME target always resolves to the SAME path — that stability is
# what makes a skill's "is there an interrupted run?" check work at all. A Bitbucket PR URL
# reduces to <workspace>-<repo>-<id>, matching what pr-parse.sh already yields; anything else
# is slugified.
#
# Exit codes: 0 ok | 2 usage
set -uo pipefail

RUNS="${RUN_LEDGER_DIR:-$HOME/.config/opencode/runs}"

die() { printf 'run-ledger: %s\n' "$1" >&2; exit 2; }

slugify() {
  printf '%s' "$1" \
    | tr '[:upper:]' '[:lower:]' \
    | sed -e 's/[^a-z0-9]\{1,\}/-/g' -e 's/^-*//' -e 's/-*$//'
}

# key_of <target> — a PR URL collapses to workspace-repo-id so the same PR always matches,
# whatever spelling of the URL was pasted (pull-requests vs pullrequests, trailing /diff,
# query strings).
key_of() {
  local t="$1" ws repo id
  if printf '%s' "$t" | grep -qE 'bitbucket\.org/[^/]+/[^/]+/(pull-requests|pullrequests)/[0-9]+'; then
    ws=$(printf '%s' "$t" | sed -E 's|.*bitbucket\.org/([^/]+)/([^/]+)/(pull-requests\|pullrequests)/([0-9]+).*|\1|')
    repo=$(printf '%s' "$t" | sed -E 's|.*bitbucket\.org/([^/]+)/([^/]+)/(pull-requests\|pullrequests)/([0-9]+).*|\2|')
    id=$(printf '%s' "$t" | sed -E 's|.*bitbucket\.org/([^/]+)/([^/]+)/(pull-requests\|pullrequests)/([0-9]+).*|\4|')
    slugify "$ws-$repo-$id"
  else
    slugify "$t"
  fi
}

MODE=path SKILL="" TARGET="" STALE=""
while [ $# -gt 0 ]; do
  case "$1" in
    --skill)  SKILL="${2:-}";  [ -n "$SKILL" ]  || die 'missing value for --skill';  shift 2 ;;
    --target) TARGET="${2:-}"; [ -n "$TARGET" ] || die 'missing value for --target'; shift 2 ;;
    --list)   MODE=list; shift ;;
    --stale)  STALE="${2:-}"; [ -n "$STALE" ] || die 'missing value for --stale'; shift 2 ;;
    -h|--help) grep '^#' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "unknown option: $1" ;;
  esac
done

if [ "$MODE" = list ]; then
  [ -d "$RUNS" ] || exit 0
  printf '%s\n' "$STALE" | grep -qE '^([0-9]+)?$' || die '--stale takes a number of days'
  for f in "$RUNS"/*.md; do
    [ -e "$f" ] || continue
    if [ -n "$STALE" ]; then
      # -mtime +N is "modified more than N days ago"; N-1 makes --stale 3 mean "3+ days".
      find "$f" -mtime "+$((STALE - 1))" 2>/dev/null | grep -q . || continue
    fi
    printf '%s\t%s\n' "$(date -r "$f" '+%Y-%m-%d %H:%M' 2>/dev/null)" "$f"
  done | sort -r
  exit 0
fi

[ -n "$SKILL" ]  || die 'usage: --skill <name> --target <pr-url|branch|path>'
[ -n "$TARGET" ] || die 'usage: --skill <name> --target <pr-url|branch|path>'

skill_slug="$(slugify "$SKILL")"
key="$(key_of "$TARGET")"
[ -n "$skill_slug" ] || die "could not derive a slug from skill: $SKILL"
[ -n "$key" ]        || die "could not derive a key from target: $TARGET"

printf '%s/%s--%s.md\n' "$RUNS" "$skill_slug" "$key"
