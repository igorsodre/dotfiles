#!/usr/bin/env bash
# pr-parse.sh — parse a Bitbucket PR reference into {workspace, repo, id}.
#
# Usage:
#   pr-parse.sh <pr-url>              # https://bitbucket.org/ws/repo/pull-requests/123 (or /pullrequests/123, trailing /diff ok)
#   pr-parse.sh <numeric-id> [--dir D]  # infers ws/repo from the git remote at D (default: cwd)
#
# Output (stdout): {"workspace":"...","repo":"...","id":"..."}
# Exit codes: 0 ok | 1 could not parse / could not infer | 2 usage / missing dep
set -uo pipefail

die() { printf 'pr-parse: %s\n' "$1" >&2; exit "${2:-2}"; }

command -v jq >/dev/null || die 'jq is required but not on PATH' 2

DIR="." ARG=""
while [ $# -gt 0 ]; do
  case "$1" in
    --dir) DIR="${2:-}"; [ -n "$DIR" ] || die '--dir needs a value' 2; shift 2 ;;
    -h|--help) grep '^#' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    --*) die "unknown option: $1" 2 ;;
    *) [ -z "$ARG" ] || die 'give exactly one PR reference' 2; ARG="$1"; shift ;;
  esac
done
[ -n "$ARG" ] || die 'usage: pr-parse.sh <pr-url | numeric-id> [--dir <repo-dir>]' 2

ws="" repo="" id=""
if printf '%s' "$ARG" | grep -qiE 'bitbucket\.org'; then
  # URL form — tolerate pull-requests / pullrequests and any trailing path.
  parsed="$(printf '%s' "$ARG" | sed -nE 's#^https?://bitbucket\.org/([^/]+)/([^/]+)/pull-?requests/([0-9]+).*#\1\t\2\t\3#p')"
  [ -n "$parsed" ] || die "could not parse PR URL: $ARG" 1
  IFS=$'\t' read -r ws repo id <<<"$parsed"
elif printf '%s' "$ARG" | grep -qE '^[0-9]+$'; then
  id="$ARG"
  remote="$(git -C "$DIR" config --get remote.origin.url 2>/dev/null)" \
    || die "bare id given but '$DIR' is not a git repo (or has no origin)" 1
  parsed="$(printf '%s' "$remote" | sed -nE 's#.*bitbucket\.org[:/]([^/]+)/([^/]+)$#\1\t\2#p')"
  [ -n "$parsed" ] || die "could not infer workspace/repo from remote: $remote" 1
  IFS=$'\t' read -r ws repo <<<"$parsed"
else
  die "not a recognized PR URL or numeric id: $ARG" 1
fi

repo="${repo%.git}"
[ -n "$ws" ] && [ -n "$repo" ] && [ -n "$id" ] || die "incomplete parse (ws='$ws' repo='$repo' id='$id')" 1

jq -n --arg ws "$ws" --arg repo "$repo" --arg id "$id" \
  '{workspace:$ws, repo:$repo, id:$id}'
