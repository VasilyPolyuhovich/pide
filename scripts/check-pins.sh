#!/bin/bash
# Fails when a top-level dependency or tool is not pinned to an exact version
# (no ^, ~, *, x, ranges, tags or "latest"), or when the npm lock file does
# not match package.json.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
fail=0

bad_npm="$(jq -r '.dependencies, (.devDependencies // {}) | to_entries[]
  | select(.value | test("^[0-9]+\\.[0-9]+\\.[0-9]+(-[0-9A-Za-z.-]+)?$") | not)
  | "\(.key)@\(.value)"' "$ROOT/toolchain/package.json")"
if [ -n "$bad_npm" ]; then
  echo "check-pins: npm dependencies not pinned to an exact version:"
  printf '%s\n' "$bad_npm" | sed 's/^/  /'
  fail=1
fi

while IFS= read -r line; do
  name="${line%%=*}"
  value="$(printf '%s' "${line#*=}" | tr -d ' "')"
  name="$(printf '%s' "$name" | tr -d ' ')"
  if ! [[ "$value" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "check-pins: mise tool not pinned to an exact version: $name = $value"
    fail=1
  fi
done < <(awk '/^\[tools\]/{t=1; next} /^\[/{t=0} t && /=/' "$ROOT/toolchain/mise.toml")

while IFS=$'\t' read -r name want; do
  got="$(jq -r --arg p "node_modules/$name" '.packages[$p].version // "missing"' "$ROOT/toolchain/package-lock.json")"
  if [ "$got" != "$want" ]; then
    echo "check-pins: package-lock has $name@$got, package.json pins $want"
    fail=1
  fi
done < <(jq -r '.dependencies | to_entries[] | "\(.key)\t\(.value)"' "$ROOT/toolchain/package.json")

[ "$fail" -eq 0 ] && echo "check-pins: all pinned"
exit "$fail"
