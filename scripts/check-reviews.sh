#!/bin/bash
# Fails when a top-level locked npm package has no review entry in
# security/package-reviews.json with the same version and integrity, or when
# the record lists a package that is no longer a dependency.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
REVIEWS="${PIDE_REVIEWS:-$ROOT/security/package-reviews.json}"
LOCK="$ROOT/toolchain/package-lock.json"
fail=0

while IFS= read -r name; do
  want_v="$(jq -r --arg p "node_modules/$name" '.packages[$p].version' "$LOCK")"
  want_i="$(jq -r --arg p "node_modules/$name" '.packages[$p].integrity' "$LOCK")"
  got_v="$(jq -r --arg n "$name" '.npm[$n].version // "none"' "$REVIEWS")"
  got_i="$(jq -r --arg n "$name" '.npm[$n].integrity // "none"' "$REVIEWS")"
  if [ "$got_v" != "$want_v" ]; then
    echo "check-reviews: $name@$want_v is locked but reviewed version is $got_v"
    fail=1
  elif [ "$got_i" != "$want_i" ]; then
    echo "check-reviews: $name@$want_v integrity differs from the reviewed tarball"
    fail=1
  elif [ -z "$(jq -r --arg n "$name" '.npm[$n] | (.reviewer // "") + (.date // "")' "$REVIEWS")" ]; then
    echo "check-reviews: $name has no reviewer/date"
    fail=1
  fi
done < <(jq -r '.dependencies | keys[]' "$ROOT/toolchain/package.json")

while IFS= read -r name; do
  if ! jq -e --arg n "$name" '.dependencies | has($n)' "$ROOT/toolchain/package.json" > /dev/null; then
    echo "check-reviews: review for $name, which is not a dependency (remove it)"
    fail=1
  fi
done < <(jq -r '.npm | keys[]' "$REVIEWS")

[ "$fail" -eq 0 ] && echo "check-reviews: every locked package reviewed"
exit "$fail"
