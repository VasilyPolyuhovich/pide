#!/bin/bash
# M1 walking skeleton: install the locked toolchain into ~/.pide/toolchain.
# Throwaway: replaced by install.sh steps in M2/M3. Run only via tests/ci/run.sh.
set -euo pipefail

if [ "${CI:-}" != "true" ]; then
  echo "install-skeleton.sh: only runs in CI (CI=true)" >&2
  exit 2
fi

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
PIDE_HOME="$HOME/.pide"
TOOLCHAIN="$PIDE_HOME/toolchain"
CACHE="$PIDE_HOME/cache"

# shellcheck source=toolchain/mise-bootstrap.env
. "$REPO/toolchain/mise-bootstrap.env"

case "$(uname -m)" in
  arm64) arch=arm64; sha="$MISE_SHA256_ARM64" ;;
  x86_64) arch=x64; sha="$MISE_SHA256_X64" ;;
  *) echo "unsupported architecture: $(uname -m)" >&2; exit 1 ;;
esac

mkdir -p "$TOOLCHAIN/bin" "$CACHE/downloads" "$CACHE/mise" "$CACHE/npm"

# 1. mise: pinned release, checksum verified before extraction.
tarball="mise-$MISE_VERSION-macos-$arch.tar.gz"
curl -fsSL --proto '=https' -o "$CACHE/downloads/$tarball" \
  "https://github.com/jdx/mise/releases/download/$MISE_VERSION/$tarball"
echo "$sha  $CACHE/downloads/$tarball" | shasum -a 256 -c -
tar -xzf "$CACHE/downloads/$tarball" -C "$CACHE/downloads"
install -m 0755 "$CACHE/downloads/mise/bin/mise" "$TOOLCHAIN/bin/mise"

export MISE_DATA_DIR="$TOOLCHAIN/mise"
export MISE_CACHE_DIR="$CACHE/mise"
export MISE_STATE_DIR="$PIDE_HOME/state/mise"
export MISE_CONFIG_DIR="$TOOLCHAIN/mise-config"
export MISE_TRUSTED_CONFIG_PATHS="$REPO/toolchain"
export MISE_YES=1

# 2. Tools from mise.lock (checksums enforced by --locked).
(cd "$REPO/toolchain" && "$TOOLCHAIN/bin/mise" install --locked)
node_bin="$(cd "$REPO/toolchain" && "$TOOLCHAIN/bin/mise" where node)/bin"
export PATH="$node_bin:$PATH"
ln -sfn "$node_bin/node" "$TOOLCHAIN/bin/node"

# 3. npm packages from package-lock.json; lifecycle scripts never run.
cp "$REPO/toolchain/package.json" "$REPO/toolchain/package-lock.json" "$TOOLCHAIN/"
(cd "$TOOLCHAIN" && npm_config_cache="$CACHE/npm" npm ci --ignore-scripts --no-audit --no-fund)

echo "node $(node --version)"
echo "pi $("$TOOLCHAIN/node_modules/.bin/pi" --version)"
echo "srt $("$TOOLCHAIN/node_modules/.bin/srt" --version)"
