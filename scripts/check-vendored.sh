#!/bin/bash
# Vendored third-party content (security/vendored-content.json) is pinned: every
# listed file must exist with the recorded SHA-256, and no unlisted file may
# appear in the vendored directories. Update with scripts/vendor_security_pack.py
# after a review, never by hand.
set -euo pipefail
ROOT="${ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"
LOCK="$ROOT/security/vendored-content.json"
fail=0

jq -e '.commit | test("^[0-9a-f]{40}$")' "$LOCK" > /dev/null || { echo "vendored: commit is not a full SHA" >&2; exit 1; }
jq -e '.reviewerNote | length > 0' "$LOCK" > /dev/null || { echo "vendored: no reviewer note" >&2; exit 1; }

while IFS=$'\t' read -r path sum; do
  if [ -L "$ROOT/$path" ]; then
    echo "vendored: $path is a symlink" >&2
    fail=1
  elif [ ! -f "$ROOT/$path" ]; then
    echo "vendored: missing $path" >&2
    fail=1
  elif [ "$(shasum -a 256 "$ROOT/$path" | cut -d' ' -f1)" != "$sum" ]; then
    echo "vendored: $path differs from the reviewed content" >&2
    fail=1
  fi
done < <(jq -r '.files[] | [.path, .sha256] | @tsv' "$LOCK")

listed="$(jq -r '.files[].path' "$LOCK" | sort)"
# Everything that is not a directory counts, symlinks included.
present="$(cd "$ROOT" && find skills/security agents/security ! -type d | sort)"
links="$(cd "$ROOT" && find skills/security agents/security -type l)"
if [ -n "$links" ]; then
  printf '%s\n' "$links" | sed 's/^/vendored: symlink not allowed: /' >&2
  fail=1
fi
extra="$(comm -13 <(printf '%s\n' "$listed") <(printf '%s\n' "$present"))"
if [ -n "$extra" ]; then
  printf '%s\n' "$extra" | sed 's/^/vendored: not in the lock (unreviewed): /' >&2
  fail=1
fi

[ "$fail" -eq 0 ] && echo "vendored content matches $(jq -r '.source + "@" + .commit[0:12]' "$LOCK")"
exit "$fail"
