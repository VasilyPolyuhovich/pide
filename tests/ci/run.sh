#!/bin/bash
# Run a command in the clean CI environment (see clean-path.sh).
# Usage: tests/ci/run.sh <command> [args...]
# Refuses to run outside CI so the real installer never touches a developer Mac.
set -euo pipefail

if [ "${CI:-}" != "true" ]; then
  echo "run.sh: only runs in CI (CI=true); use --dry-run locally" >&2
  exit 2
fi
if [ -z "${RUNNER_TEMP:-}" ]; then
  echo "run.sh: RUNNER_TEMP is not set" >&2
  exit 2
fi
if [ "$#" -eq 0 ]; then
  echo "usage: run.sh <command> [args...]" >&2
  exit 2
fi

# shellcheck source=tests/ci/clean-path.sh
. "$(cd "$(dirname "$0")" && pwd)/clean-path.sh"
mkdir -p "$PIDE_CI_HOME"

env_args=()
for name in $PIDE_CI_KEEP; do
  if [ -n "${!name+x}" ]; then
    env_args+=("$name=${!name}")
  fi
done

exec /usr/bin/env -i ${env_args[@]+"${env_args[@]}"} \
  HOME="$PIDE_CI_HOME" PATH="$PIDE_CI_PATH" SHELL=/bin/bash LANG=en_US.UTF-8 \
  "$@"
