#!/usr/bin/env bash
# superplan-slug.sh — derive the superplan ledger directory and path.
#
# Owns the slug rule so it can't be mis-derived by hand: a wrong slug means resume looks in
# a directory that doesn't exist and silently finds no prior session.
#
# Usage:
#   superplan-slug.sh                      # -> <cwd-slug>            (e.g. projects)
#   superplan-slug.sh --dir /path/to/repo  # -> <slug of that dir>
#   superplan-slug.sh --ledger "<topic>"   # -> full ledger path for today
#   superplan-slug.sh --dir D --ledger "<topic>"
#
# Slug rule: basename, lowercased, every run of non-alphanumerics collapsed to a single
# "-", leading/trailing "-" trimmed.
#
# Exit codes: 0 ok | 2 usage
set -uo pipefail

die() { printf 'superplan-slug: %s\n' "$1" >&2; exit 2; }

slugify() {
  printf '%s' "$1" \
    | tr '[:upper:]' '[:lower:]' \
    | sed -e 's/[^a-z0-9]\{1,\}/-/g' -e 's/^-*//' -e 's/-*$//'
}

DIR="$PWD" TOPIC=""
while [ $# -gt 0 ]; do
  case "$1" in
    --dir)    DIR="${2:-}"; [ -n "$DIR" ] || die 'missing value for --dir'; shift 2 ;;
    --ledger) TOPIC="${2:-}"; [ -n "$TOPIC" ] || die 'missing value for --ledger'; shift 2 ;;
    -h|--help) grep '^#' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "unknown option: $1" ;;
  esac
done

cwd_slug="$(slugify "$(basename "$DIR")")"
[ -n "$cwd_slug" ] || die "could not derive a slug from: $DIR"

if [ -z "$TOPIC" ]; then
  printf '%s\n' "$cwd_slug"
  exit 0
fi

topic_slug="$(slugify "$TOPIC")"
[ -n "$topic_slug" ] || die "could not derive a slug from topic: $TOPIC"

printf '%s/.superplan/%s/%s-%s.md\n' "$HOME" "$cwd_slug" "$(date +%Y-%m-%d)" "$topic_slug"
