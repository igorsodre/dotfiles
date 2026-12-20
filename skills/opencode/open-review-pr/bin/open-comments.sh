#!/usr/bin/env bash
# open-comments.sh --me <uuid> [--marker <str>]   (comments JSON on stdin)
#
# Reads a Bitbucket PR comments payload — either {"values":[...]} or a bare [...] —
# and returns the top-level comments that still need addressing:
#   - not deleted
#   - top-level (no parent)
#   - not authored by --me (your own comments aren't yours to address)
#   - thread not resolved
#   - no direct reply authored by --me (a previous run / manual handling)
# Transport-agnostic: feed it JSON from the Bitbucket MCP or from bb-api.sh.
#
# Output (stdout): {"units":[...comment objects...], "skipped": <int>}
# Exit codes: 0 ok | 2 usage / missing dep
set -uo pipefail

die() { printf 'open-comments: %s\n' "$1" >&2; exit 2; }
command -v jq >/dev/null || die 'jq is required but not on PATH'

ME=""
while [ $# -gt 0 ]; do
  case "$1" in
    --me) ME="${2:-}"; shift 2 ;;
    --marker) shift 2 ;;   # reserved; accepted for forward-compat, not used in filtering
    -h|--help) grep '^#' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "unknown arg: $1" ;;
  esac
done
[ -n "$ME" ] || die 'usage: open-comments.sh --me <uuid>  (comments JSON on stdin)'

jq --arg me "$ME" '
  (if type=="array" then . else .values end) as $raw
  | [ $raw[] | select(.deleted != true) ]                                   as $live
  | [ $live[] | select(.parent == null) ]                                   as $tops
  | [ $live[] | select(.parent != null and .user.uuid == $me) | .parent.id ] as $replied
  | [ $tops[] | select(
        (.resolution == null)
        and (.user.uuid != $me)
        and (((.id) as $tid | $replied | index($tid)) | not)
     ) ]                                                                     as $units
  | { units: $units, skipped: (($tops | length) - ($units | length)) }
'
