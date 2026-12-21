#!/bin/bash
# Run a command inside the same srt sandbox that bin/pide uses (same policy,
# profile, model hosts and environment), instead of Pi.
# Usage: tests/sandbox/run-in-pide.sh <command> [args...]   (CI only)
set -euo pipefail

if [ "${CI:-}" != "true" ]; then
  echo "run-in-pide.sh: only runs in CI (CI=true)" >&2
  exit 2
fi

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck source=lib/launch.sh
. "$REPO/lib/launch.sh"

PIDE_SETTINGS=""
trap 'rm -f "$PIDE_SETTINGS"' EXIT
pide_prepare "$REPO" || exit 1

status=0
"$SRT" --settings "$PIDE_SETTINGS" -- "$@" || status=$?
exit "$status"
