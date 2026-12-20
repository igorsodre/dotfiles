#!/usr/bin/env bash
# confirm-line.sh <path> <snippet> — the anti-hallucination line check.
# Prints the 1-based line number of the FIRST exact (fixed-string) match of <snippet>
# in <path>. Prints "NO_MATCH" and exits 1 when the snippet is not found — the caller
# treats NO_MATCH as a strong "refuted / code isn't there" signal.
#
# Exit codes: 0 found (line on stdout) | 1 NO_MATCH | 2 usage / no such file
set -uo pipefail

die() { printf 'confirm-line: %s\n' "$1" >&2; exit 2; }
[ $# -eq 2 ] || die 'usage: confirm-line.sh <path> <snippet>'
path="$1"; snippet="$2"
[ -f "$path" ] || die "no such file: $path"

line="$(grep -n -F -m1 -e "$snippet" -- "$path" 2>/dev/null | cut -d: -f1 || true)"
if [ -n "$line" ]; then
  printf '%s\n' "$line"; exit 0
else
  printf 'NO_MATCH\n'; exit 1
fi
