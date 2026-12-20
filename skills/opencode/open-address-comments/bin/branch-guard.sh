#!/usr/bin/env bash
# branch-guard.sh — verify the local working branch matches a PR before acting on it.
# This is a SAFETY GATE: a mismatch exits non-zero so the caller cannot proceed.
#
# Modes:
#   branch-guard.sh --source-branch B --source-repo ws/repo --dest-repo ws/repo [--dir D]
#       Reads the local branch + origin repo from git at D (default cwd), compares.
#   branch-guard.sh --check <local_branch> <local_repo> <source_branch> <source_repo> <dest_repo>
#       Pure comparison, no git (used by tests).
#
# Expected repo = source_repo when it differs from dest_repo (a fork), else dest_repo.
# Match requires: local branch == source_branch AND local origin repo == expected repo.
#
# Output (stdout): {"match":bool,"expected":{...},"actual":{...},"reason":"..."}
# Exit codes: 0 match | 3 MISMATCH | 1 error | 2 usage / missing dep
set -uo pipefail

die() { printf 'branch-guard: %s\n' "$1" >&2; exit "${2:-2}"; }
command -v jq >/dev/null || die 'jq is required but not on PATH' 2

# compare <local_branch> <local_repo> <source_branch> <source_repo> <dest_repo>
# Prints the JSON verdict; returns 0 on match, 1 on mismatch.
compare() {
  local lb="$1" lr="$2" sb="$3" sr="$4" dr="$5" expected match reason
  if [ "$sr" != "$dr" ]; then expected="$sr"; else expected="$dr"; fi
  if [ "$lb" = "$sb" ] && [ "$lr" = "$expected" ]; then
    match=true;  reason="local branch and repo match the PR"
  elif [ "$lb" != "$sb" ]; then
    match=false; reason="branch mismatch: on '$lb', but the PR's source branch is '$sb'"
  else
    match=false; reason="repo mismatch: local origin is '$lr', but the PR is in '$expected'"
  fi
  jq -n --argjson match "$match" \
        --arg eb "$sb" --arg er "$expected" --arg ab "$lb" --arg ar "$lr" --arg reason "$reason" \
        '{match:$match, expected:{branch:$eb,repo:$er}, actual:{branch:$ab,repo:$ar}, reason:$reason}'
  [ "$match" = true ]
}

if [ "${1:-}" = "--check" ]; then
  shift
  [ $# -eq 5 ] || die 'usage: --check <local_branch> <local_repo> <source_branch> <source_repo> <dest_repo>' 2
  if compare "$1" "$2" "$3" "$4" "$5"; then exit 0; else exit 3; fi
fi

DIR="." SB="" SR="" DR=""
while [ $# -gt 0 ]; do
  case "$1" in
    --dir) DIR="${2:-}"; shift 2 ;;
    --source-branch) SB="${2:-}"; shift 2 ;;
    --source-repo)   SR="${2:-}"; shift 2 ;;
    --dest-repo)     DR="${2:-}"; shift 2 ;;
    -h|--help) grep '^#' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "unknown option: $1" 2 ;;
  esac
done
[ -n "$SB" ] && [ -n "$SR" ] && [ -n "$DR" ] || die 'usage: --source-branch B --source-repo ws/repo --dest-repo ws/repo [--dir D]' 2

lb="$(git -C "$DIR" rev-parse --abbrev-ref HEAD 2>/dev/null)" || die "'$DIR' is not a git repo" 1
remote="$(git -C "$DIR" config --get remote.origin.url 2>/dev/null)" || die "no origin remote at '$DIR'" 1
lr="$(printf '%s' "$remote" | sed -nE 's#.*bitbucket\.org[:/]([^/]+)/([^/]+)$#\1/\2#p')"
lr="${lr%.git}"
[ -n "$lr" ] || die "could not parse workspace/repo from origin: $remote" 1

if compare "$lb" "$lr" "$SB" "$SR" "$DR"; then exit 0; else exit 3; fi
