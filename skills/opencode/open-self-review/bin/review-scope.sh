#!/usr/bin/env bash
# review-scope.sh — compute review scope + size tier for a branch.
#
# Modes:
#   review-scope.sh [--dir D] [--base BASE] [--diff-out PATH]
#       Full mode (local git): fetch origin, detect base, merge-base, save the diff,
#       count changed lines/files, derive the size tier, list untracked files.
#   review-scope.sh --tier <lines_changed> <files_changed>
#       Pure tier computation only — for review-pr (which sizes off the Bitbucket
#       diffstat, the authoritative changed-line set) and for tests. Prints the bare
#       tier word (tiny|normal|large).
#
# Size tiers (single source of truth for self-review AND review-pr):
#   tiny   = <=30 lines changed AND <=2 files changed
#   large  = >=400 lines changed OR >=15 files changed
#   normal = everything in between
#
# Full-mode output (stdout):
#   {"base","merge_base","diff_path","lines_changed","files_changed","size_tier","untracked":[...]}
# Exit codes: 0 ok | 1 error | 2 usage / missing dep
set -uo pipefail

die() { printf 'review-scope: %s\n' "$1" >&2; exit "${2:-2}"; }
command -v jq >/dev/null || die 'jq is required but not on PATH' 2

# tier_of <lines> <files> -> echoes tiny|normal|large
tier_of() {
  local lines="$1" files="$2"
  if [ "$lines" -le 30 ] && [ "$files" -le 2 ]; then echo tiny
  elif [ "$lines" -ge 400 ] || [ "$files" -ge 15 ]; then echo large
  else echo normal; fi
}

if [ "${1:-}" = "--tier" ]; then
  shift
  [ $# -eq 2 ] || die 'usage: --tier <lines_changed> <files_changed>' 2
  printf '%s\n' "$1$2" | grep -qE '^[0-9]+$' || die '--tier args must be integers' 2
  tier_of "$1" "$2"
  exit 0
fi

# --diffstat: sum a Bitbucket diffstat payload and derive the tier in one step.
# Accepts several files so paginated pages concatenate here rather than by hand, and each
# file may be {"values":[...]} or a bare [...]. Replaces a jq expression the caller used to
# transcribe — transcription is exactly where a silent miscount enters.
if [ "${1:-}" = "--diffstat" ]; then
  shift
  [ $# -ge 1 ] || die 'usage: --diffstat <diffstat.json> [more.json ...]' 2
  for f in "$@"; do [ -f "$f" ] || die "no such diffstat file: $f" 2; done
  read -r lines files <<EOF
$(jq -s '[.[] | if type == "object" then (.values // []) else . end] | add // []
         | {l: ([.[] | ((.lines_added // 0) + (.lines_removed // 0))] | add // 0),
            f: length}
         | "\(.l) \(.f)"' -r "$@" 2>/dev/null || echo "ERR ERR")
EOF
  [ "$lines" = ERR ] && die 'could not parse diffstat JSON' 1
  printf '{"lines_changed":%s,"files_changed":%s,"size_tier":"%s"}\n' \
    "$lines" "$files" "$(tier_of "$lines" "$files")"
  exit 0
fi

DIR="." BASE="" DIFF_OUT=""
while [ $# -gt 0 ]; do
  case "$1" in
    --dir) DIR="${2:-}"; shift 2 ;;
    --base) BASE="${2:-}"; shift 2 ;;
    --diff-out) DIFF_OUT="${2:-}"; shift 2 ;;
    -h|--help) grep '^#' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "unknown option: $1" 2 ;;
  esac
done

git -C "$DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1 || die "not a git repo: $DIR" 1

# Best-effort refresh; never hard-fail (offline is survivable, just note staleness).
git -C "$DIR" fetch origin --quiet 2>/dev/null \
  || printf 'review-scope: warning: git fetch failed; comparing against possibly-stale refs\n' >&2

# Base detection: honor --base; else the remote HEAD; else main, master, develop.
#
# The remote HEAD goes FIRST because it is what the default branch actually *is*. Guessing
# origin/main ahead of it meant a repo whose default is develop (or anything else) reviewed
# against a merely-existing main — the wrong base, silently, feeding the wrong size tier.
if [ -z "$BASE" ]; then
  ref="$(git -C "$DIR" symbolic-ref --quiet refs/remotes/origin/HEAD 2>/dev/null || true)"
  if [ -n "$ref" ]; then
    BASE="${ref#refs/remotes/}"
  else
    for cand in origin/main origin/master origin/develop; do
      if git -C "$DIR" rev-parse --verify --quiet "$cand" >/dev/null; then BASE="$cand"; break; fi
    done
    [ -n "$BASE" ] || die "could not determine base branch; pass --base" 1
  fi
fi
git -C "$DIR" rev-parse --verify --quiet "$BASE" >/dev/null || die "base not found: $BASE" 1

MB="$(git -C "$DIR" merge-base "$BASE" HEAD)" || die "merge-base failed for $BASE..HEAD" 1
[ -n "$DIFF_OUT" ] || DIFF_OUT="$(mktemp -t review-scope.XXXXXX.diff)"
git -C "$DIR" diff "$MB" > "$DIFF_OUT" || die "git diff failed" 1

read -r lines files < <(
  git -C "$DIR" diff --numstat "$MB" \
    | awk '{added+=($1=="-"?0:$1); removed+=($2=="-"?0:$2); files++} END{printf "%d %d\n", (added+removed)+0, files+0}'
)
tier="$(tier_of "$lines" "$files")"
untracked_json="$(git -C "$DIR" ls-files --others --exclude-standard | jq -R . | jq -s .)"

jq -n --arg base "$BASE" --arg mb "$MB" --arg diff "$DIFF_OUT" \
      --argjson lines "$lines" --argjson files "$files" --arg tier "$tier" \
      --argjson untracked "$untracked_json" \
      '{base:$base, merge_base:$mb, diff_path:$diff, lines_changed:$lines, files_changed:$files, size_tier:$tier, untracked:$untracked}'
