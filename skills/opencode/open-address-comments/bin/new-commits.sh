#!/usr/bin/env bash
# new-commits.sh --dir D --prior SHA --branch BRANCH [--remote origin]
#
# Detect commits that landed on a PR's source branch since we last looked, and bring
# the local checkout up to date. Fetches BRANCH, compares the new remote head to the
# prior SHA; if it moved, lists the touched files and hard-resets the checkout to it.
#
# Output (stdout): {"changed":bool,"old":SHA,"new":SHA,"touched_files":[...]}
# Exit codes: 0 ok | 1 error | 2 usage / missing dep
set -uo pipefail

die() { printf 'new-commits: %s\n' "$1" >&2; exit "${2:-2}"; }
command -v jq >/dev/null || die 'jq is required but not on PATH' 2

DIR="" PRIOR="" BRANCH="" REMOTE="origin"
while [ $# -gt 0 ]; do
  case "$1" in
    --dir) DIR="${2:-}"; shift 2 ;;
    --prior) PRIOR="${2:-}"; shift 2 ;;
    --branch) BRANCH="${2:-}"; shift 2 ;;
    --remote) REMOTE="${2:-}"; shift 2 ;;
    -h|--help) grep '^#' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "unknown arg: $1" 2 ;;
  esac
done
[ -n "$DIR" ] && [ -n "$PRIOR" ] && [ -n "$BRANCH" ] || die 'usage: --dir D --prior SHA --branch BRANCH [--remote origin]' 2
git -C "$DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1 || die "not a git repo: $DIR" 1

git -C "$DIR" fetch --filter=blob:none "$REMOTE" "$BRANCH" --quiet 2>/dev/null \
  || git -C "$DIR" fetch "$REMOTE" "$BRANCH" --quiet 2>/dev/null \
  || die "fetch of $REMOTE/$BRANCH failed" 1
NEW="$(git -C "$DIR" rev-parse "$REMOTE/$BRANCH" 2>/dev/null)" || die "cannot resolve $REMOTE/$BRANCH" 1

if [ "$NEW" = "$PRIOR" ]; then
  jq -n --arg old "$PRIOR" --arg new "$NEW" '{changed:false, old:$old, new:$new, touched_files:[]}'
  exit 0
fi

touched_json="$(git -C "$DIR" diff "$PRIOR".."$NEW" --name-only | jq -R . | jq -s .)"
git -C "$DIR" reset --hard "$NEW" --quiet 2>/dev/null || die "reset to $NEW failed" 1
jq -n --arg old "$PRIOR" --arg new "$NEW" --argjson touched "$touched_json" \
  '{changed:true, old:$old, new:$new, touched_files:$touched}'
