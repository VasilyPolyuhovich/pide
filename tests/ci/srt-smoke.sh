#!/bin/bash
# CI only: render the default policy and check that srt accepts it and runs a
# command under it. Run after install-skeleton.sh, via tests/ci/run.sh.
set -euo pipefail

if [ "${CI:-}" != "true" ]; then
  echo "srt-smoke.sh: only runs in CI (CI=true)" >&2
  exit 2
fi

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
TOOLCHAIN="$HOME/.pide/toolchain"
node_bin="$(cd "$REPO/toolchain" && MISE_DATA_DIR="$TOOLCHAIN/mise" \
  MISE_TRUSTED_CONFIG_PATHS="$REPO/toolchain" "$TOOLCHAIN/bin/mise" where node)/bin"
export PATH="$node_bin:$PATH"

# shellcheck source=lib/sandbox.sh
. "$REPO/lib/sandbox.sh"
settings="$(mktemp)"
trap 'rm -f "$settings"' EXIT
sandbox_render "$REPO/config/sandbox/base.json" "$REPO/config/profiles/default.json" \
  llm.example.com > "$settings"

"$TOOLCHAIN/node_modules/.bin/srt" --settings "$settings" /bin/echo "srt: sandboxed command ran"
