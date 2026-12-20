#!/usr/bin/env bash
# bb-api.sh — Bitbucket Cloud REST helper, used as the curl fallback when the Bitbucket MCP
# transport fails. See ~/.config/opencode/skills/open-address-comments/references/bitbucket-fallback.md for the MCP -> curl -> ask-user ladder.
#
# Auth: HTTP Basic with an Atlassian API token. The username MUST be the Atlassian account email
# (`x-token-auth` is Git-over-HTTPS only; `Bearer` is for OAuth / access tokens). App passwords reached
# EOL 2026-07-28, so API-token-over-Basic is the only remaining Basic option.
#   https://support.atlassian.com/bitbucket-cloud/docs/using-api-tokens/
#
# Usage:
#   bb-api.sh get      <path>   # auto-paginates `next`, aggregates to {"values":[...]}
#   bb-api.sh get-raw  <path>   # follows redirects, no JSON assumptions (use for /diff)
#   bb-api.sh post     <path>   # JSON body on stdin
#   bb-api.sh whoami            # shorthand for `get /user`
# <path> is everything after /2.0, e.g. /repositories/ws/repo/pullrequests/1566
#
# Exit codes: 0 ok | 1 request failed (HTTP >=4xx, body on stderr) | 2 missing credentials/usage.

set -uo pipefail

API="https://api.bitbucket.org/2.0"

# Prefer the canonical spelling; fall back to the currently-exported misspelling so that fixing the
# typo in ~/.profile does not break this script.
EMAIL="${BITBUCKET_EMAIL:-${BITBUTCKET_EMAIL:-}}"
TOKEN="${ATLASSIAN_API_TOKEN:-}"

die() {
  printf 'bb-api: %s\n' "$1" >&2
  exit "${2:-2}"
}

[ -n "$EMAIL" ] || die 'no email set — export BITBUCKET_EMAIL (or BITBUTCKET_EMAIL)' 2
[ -n "$TOKEN" ] || die 'no token set — export ATLASSIAN_API_TOKEN' 2
command -v jq >/dev/null || die 'jq is required but not on PATH' 2

# Perform a request. Credentials go in via a `-K -` config on stdin so the token never appears in
# argv (and therefore never in `ps` output). Prints the body on success; on HTTP >=400 prints the
# body to stderr and returns 1.
req() {
  local body code
  body="$(mktemp)" || die 'could not create temp file' 2
  code="$(
    printf 'user = "%s:%s"\n' "$EMAIL" "$TOKEN" |
      curl -sS -K - --retry 2 --retry-connrefused --max-time 60 \
        -o "$body" -w '%{http_code}' "$@"
  )"
  local curl_rc=$?
  if [ "$curl_rc" -ne 0 ]; then
    printf 'bb-api: curl failed (exit %s)\n' "$curl_rc" >&2
    cat "$body" >&2
    rm -f "$body"
    return 1
  fi
  if [ "${code:-000}" -ge 400 ] 2>/dev/null; then
    printf 'bb-api: HTTP %s\n' "$code" >&2
    cat "$body" >&2
    printf '\n' >&2
    rm -f "$body"
    return 1
  fi
  cat "$body"
  rm -f "$body"
}

# GET with automatic pagination. Bitbucket paginated responses carry `values` plus an absolute `next`
# URL; the docs say to follow `next` verbatim rather than constructing page URLs. Non-paginated
# responses (no `values` key) are printed unchanged.
cmd_get() {
  local url="$API$1" page acc='[]' next
  while [ -n "$url" ]; do
    page="$(req "$url")" || return 1
    if ! jq -e 'type == "object" and has("values")' >/dev/null 2>&1 <<<"$page"; then
      printf '%s\n' "$page" # single object (PR metadata, /user, ...)
      return 0
    fi
    acc="$(jq -c --argjson acc "$acc" '$acc + .values' <<<"$page")" || return 1
    next="$(jq -r '.next // ""' <<<"$page")"
    url="$next" # absolute URL — do not re-prefix with $API
  done
  jq -n --argjson values "$acc" '{values: $values}'
}

# GET following redirects, emitted verbatim. The PR /diff endpoint answers 302 by design; the target
# stays on api.bitbucket.org so curl re-sends credentials (no --location-trusted needed). Note the
# redirect target requires `repository` scope, not just `pullrequest`.
cmd_get_raw() {
  req -L "$API$1"
}

# POST with a JSON body read from stdin. The body is staged in a temp file because stdin is already
# used for the credentials config.
cmd_post() {
  local path="$1" body rc
  body="$(mktemp)" || die 'could not create temp file' 2
  cat >"$body"
  req -X POST -H 'Content-Type: application/json' --data-binary "@$body" "$API$path"
  rc=$?
  rm -f "$body"
  return $rc
}

case "${1:-}" in
  get)     [ $# -eq 2 ] || die 'usage: bb-api.sh get <path>' 2;      cmd_get "$2" ;;
  get-raw) [ $# -eq 2 ] || die 'usage: bb-api.sh get-raw <path>' 2;  cmd_get_raw "$2" ;;
  post)    [ $# -eq 2 ] || die 'usage: bb-api.sh post <path> (JSON body on stdin)' 2; cmd_post "$2" ;;
  whoami)  cmd_get /user ;;
  *)       die 'usage: bb-api.sh {get|get-raw|post|whoami} <path>' 2 ;;
esac
