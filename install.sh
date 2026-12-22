#!/bin/bash
# pide installer: turns this Mac into a sandboxed Pi coding-agent workstation.
#
#   ./install.sh [--dry-run] [--yes] [--model-host HOST] [--model-id ID]
#   ./install.sh --uninstall [--dry-run] [--yes]
#
# Everything goes into ~/.pide plus one link, ~/.local/bin/pide. The user's
# own Pi config (~/.pi) and ~/.config are never touched, so --uninstall is
# "remove ~/.pide and the link" (Keychain items only on request).
set -euo pipefail

REPO="$(cd "$(dirname "$0")" && pwd)"
PIDE_HOME="$HOME/.pide"
SHARE="$PIDE_HOME/share"
TOOLCHAIN="$PIDE_HOME/toolchain"
AGENT="$PIDE_HOME/agent"
LINK_DIR="$HOME/.local/bin"
NPM_PACKAGES="@cortexkit/aft-pi @gotgenes/pi-permission-system @juicesharp/rpiv-todo @narumitw/pi-plan-mode @seangle/pi-remember pi-subagents"

DRY=0
YES=0
UNINSTALL=0
MODEL_HOST=""
MODEL_ID=""

say() { printf '==> %s\n' "$*"; }
warn() { printf 'warning: %s\n' "$*" >&2; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

# Run a command, or only print it with --dry-run.
run() {
  if [ "$DRY" -eq 1 ]; then
    printf '    would run: %s\n' "$*"
  else
    "$@"
  fi
}

# Write stdin to a file (mode given), or only name it with --dry-run.
# Changes go to a file, not a variable: write_file often runs at the end of a
# pipe, in a subshell.
CHANGE_LOG="$(mktemp "${TMPDIR:-/tmp}/pide-install-changes.XXXXXX")"
trap 'rm -f "$CHANGE_LOG"' EXIT
changed() { printf '      %s\n' "$1" >> "$CHANGE_LOG"; }

# Write stdin to a file only when content or mode differ (counted as a change).
write_file() {
  local path="$1" mode="$2" tmp
  if [ "$DRY" -eq 1 ]; then
    printf '    would write: %s\n' "$path"
    cat > /dev/null
    return 0
  fi
  mkdir -p "$(dirname "$path")"
  tmp="$(mktemp "$(dirname "$path")/.pide-write.XXXXXX")"
  cat > "$tmp"
  if [ -f "$path" ] && cmp -s "$tmp" "$path" && [ "$(stat -f '%Lp' "$path")" = "${mode#0}" ]; then
    rm -f "$tmp"
    return 0
  fi
  chmod "$mode" "$tmp"
  mv -f "$tmp" "$path"
  changed "$path"
}

usage() {
  sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --dry-run) DRY=1 ;;
    --yes | -y) YES=1 ;;
    --uninstall) UNINSTALL=1 ;;
    --model-host) MODEL_HOST="${2:?--model-host needs a value}"; shift ;;
    --model-id) MODEL_ID="${2:?--model-id needs a value}"; shift ;;
    -h | --help) usage; exit 0 ;;
    *) die "unknown option: $1 (see --help)" ;;
  esac
  shift
done

interactive() { [ "$YES" -eq 0 ] && [ -t 0 ]; }

# Ask until the answer passes the check; an empty answer keeps the default.
ask() { # ask <prompt> <default> <check-regex>
  local answer
  while :; do
    printf '%s [%s]: ' "$1" "$2" >&2
    IFS= read -r answer || exit 1
    answer="${answer:-$2}"
    if printf '%s' "$answer" | grep -Eq "$3"; then
      printf '%s' "$answer"
      return 0
    fi
    echo "  not valid, try again" >&2
  done
}

# ---------------------------------------------------------------------------
uninstall() {
  say "Uninstalling pide"
  # The manifest lists what install.sh created outside ~/.pide.
  local manifest="$PIDE_HOME/install-manifest.json" dirs="" items="pide.runpod pide.anthropic pide.openai"
  if [ -f "$manifest" ]; then
    dirs="$(jq -r '.createdDirs[]?' "$manifest")"
    items="$(jq -r '(.keychainServices // [])[]' "$manifest" | tr '\n' ' ')"
  fi
  if [ -L "$LINK_DIR/pide" ]; then
    run rm -f "$LINK_DIR/pide"
  fi
  if [ -d "$PIDE_HOME" ]; then
    run rm -rf "$PIDE_HOME"
  fi
  # Directories install.sh created (deepest first), only if now empty.
  local d
  while IFS= read -r d; do
    if [ -z "$d" ] || [ ! -d "$d" ]; then continue; fi
    if [ -z "$(ls -A "$d")" ]; then
      run rmdir "$d"
    else
      say "Kept $d (not empty)"
    fi
  done <<< "$dirs"
  local item
  for item in $items; do
    security find-generic-password -s "$item" > /dev/null 2>&1 || continue
    if interactive && [ "$(ask "Delete Keychain item $item?" n '^[yYnN]$')" = y ]; then
      run security delete-generic-password -s "$item" > /dev/null
    else
      say "Kept Keychain item $item (remove with: security delete-generic-password -s $item)"
    fi
  done
  say "Done. ~/.pi was not touched."
}

if [ "$UNINSTALL" -eq 1 ]; then
  uninstall
  exit 0
fi

# ---------------------------------------------------------------------------
say "Preflight"
[ "$(uname -s)" = Darwin ] || die "macOS only"
[ "$(id -u)" -ne 0 ] || die "do not run as root"
os_major="$(sw_vers -productVersion | cut -d. -f1)"
[ "$os_major" -ge 15 ] || die "macOS 15 or later required (found $(sw_vers -productVersion))"
case "$(uname -m)" in
  arm64) arch=arm64 ;;
  x86_64) arch=x64 ;;
  *) die "unsupported architecture: $(uname -m)" ;;
esac
xcode-select -p > /dev/null 2>&1 || die "Xcode Command Line Tools missing: run xcode-select --install"
command -v jq > /dev/null || die "jq missing (ships with macOS 15)"
[ "$DRY" -eq 1 ] && say "Dry run: nothing will be changed"

# Configuration (~/.pide/pide.json, lib/config.sh): kept when it exists, or
# migrated from an older install; otherwise the vLLM endpoint comes from the
# flags or a prompt. --model-host / --model-id update the "runpod" provider
# and make it active.
# shellcheck disable=SC2317,SC2329  # called by lib/config.sh
_pide_err() { echo "install.sh: $*" >&2; }
# shellcheck source=lib/config.sh
. "$REPO/lib/config.sh"
CONFIG_FILE="$PIDE_HOME/pide.json"
host_re='^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)+(:[0-9]{1,5})?$'
CONFIG_JSON=""
if [ -f "$CONFIG_FILE" ]; then
  CONFIG_JSON="$(cat "$CONFIG_FILE")"
else
  CONFIG_JSON="$(config_from_legacy "$AGENT")"
fi
if [ -z "$CONFIG_JSON" ] || [ -n "$MODEL_HOST$MODEL_ID" ]; then
  if [ -n "$CONFIG_JSON" ]; then
    [ -n "$MODEL_HOST" ] || MODEL_HOST="$(jq -r '.providers.runpod.url // empty | capture("^https?://(?<h>[^/]+)").h' <<< "$CONFIG_JSON")"
    [ -n "$MODEL_ID" ] || MODEL_ID="$(jq -r '(.providers.runpod.models // [])[0] // empty' <<< "$CONFIG_JSON")"
  fi
  if [ -z "$MODEL_HOST" ] && interactive; then
    MODEL_HOST="$(ask "vLLM host (exact, e.g. abc123-8000.proxy.runpod.net)" "" "$host_re")"
  fi
  if [ -z "$MODEL_ID" ] && interactive; then
    MODEL_ID="$(ask "Model id served by vLLM" "" '^[^[:space:]]+$')"
  fi
  [ -n "$MODEL_HOST" ] || die "model host needed: --model-host HOST"
  [ -n "$MODEL_ID" ] || die "model id needed: --model-id ID"
  printf '%s' "$MODEL_HOST" | grep -Eq "$host_re" || die "model host must be an exact host name: $MODEL_HOST"
  CONFIG_JSON="$(jq -n --argjson c "${CONFIG_JSON:-null}" --arg url "https://$MODEL_HOST/v1" --arg m "$MODEL_ID" '
    {version: 1, profile: "default", maskKeys: true} + ($c // {})
    | .providers.runpod = {url: $url, api: "openai-completions", models: [$m]}
    | .provider = "runpod" | .model = $m')"
fi
config_check "$CONFIG_JSON" || die "invalid configuration in $CONFIG_FILE: fix it (pide config edit) or remove the file"
ACTIVE="$(config_get .provider <<< "$CONFIG_JSON")"
ACTIVE_MODEL="$(config_get .model <<< "$CONFIG_JSON")"
ACTIVE_URL="$(jq -r --arg p "$ACTIVE" '.providers[$p].url' <<< "$CONFIG_JSON")"

# ---------------------------------------------------------------------------
say "Copying pide files to $SHARE"
SHARE_DIRS="bin lib config toolchain extensions skills templates"
share_same=1
for d in $SHARE_DIRS; do
  if ! share_diff="$(diff -rq "$REPO/$d" "$SHARE/$d" 2>&1)"; then
    share_same=0
    share_why="$(printf '%s\n' "$share_diff" | head -1)"
  fi
done
if [ "$share_same" -eq 0 ]; then
  run rm -rf "$SHARE"
  run mkdir -p "$SHARE"
  for d in $SHARE_DIRS; do
    run cp -R "$REPO/$d" "$SHARE/$d"
  done
  changed "$SHARE (${share_why:-new})"
fi

# ---------------------------------------------------------------------------
say "Installing mise (pinned, checksum verified)"
# shellcheck source=toolchain/mise-bootstrap.env
. "$REPO/toolchain/mise-bootstrap.env"
case "$arch" in
  arm64) mise_sha="$MISE_SHA256_ARM64" ;;
  x64) mise_sha="$MISE_SHA256_X64" ;;
esac
dl="$PIDE_HOME/cache/downloads"
tarball="mise-$MISE_VERSION-macos-$arch.tar.gz"
run mkdir -p "$dl" "$TOOLCHAIN/bin"
if [ "$DRY" -eq 1 ] || ! { [ -f "$dl/$tarball" ] && echo "$mise_sha  $dl/$tarball" | shasum -a 256 -c - > /dev/null 2>&1; }; then
  run curl -fsSL --proto '=https' -o "$dl/$tarball" \
    "https://github.com/jdx/mise/releases/download/$MISE_VERSION/$tarball"
  if [ "$DRY" -eq 0 ]; then
    echo "$mise_sha  $dl/$tarball" | shasum -a 256 -c - > /dev/null || die "mise checksum mismatch"
  fi
fi
run tar -xzf "$dl/$tarball" -C "$dl"
if [ "$DRY" -eq 1 ] || ! cmp -s "$dl/mise/bin/mise" "$TOOLCHAIN/bin/mise"; then
  run install -m 0755 "$dl/mise/bin/mise" "$TOOLCHAIN/bin/mise"
  changed "$TOOLCHAIN/bin/mise"
fi

export MISE_DATA_DIR="$TOOLCHAIN/mise"
export MISE_CACHE_DIR="$PIDE_HOME/cache/mise"
export MISE_STATE_DIR="$PIDE_HOME/state/mise"
export MISE_CONFIG_DIR="$TOOLCHAIN/mise-config"
export MISE_TRUSTED_CONFIG_PATHS="$SHARE/toolchain"
export MISE_YES=1

say "Installing tools from mise.lock (Node, Python, uv, ruff, ripgrep, fd)"
run sh -c "cd '$SHARE/toolchain' && '$TOOLCHAIN/bin/mise' install --locked"
for bin in node npm npx python3 uv uvx ruff rg fd; do
  if [ "$DRY" -eq 1 ]; then
    printf '    would link: %s\n' "$TOOLCHAIN/bin/$bin"
  else
    target="$(cd "$SHARE/toolchain" && "$TOOLCHAIN/bin/mise" which "$bin")"
    if [ "$(readlink "$TOOLCHAIN/bin/$bin" 2> /dev/null)" != "$target" ]; then
      ln -sfn "$target" "$TOOLCHAIN/bin/$bin"
      changed "$TOOLCHAIN/bin/$bin"
    fi
  fi
done
# The toolchain is read-only in the sandbox; tools that run Python with -I
# (pyright does) ignore PYTHONPYCACHEPREFIX and try to write bytecode next
# to the stdlib. Compile it once here instead.
run sh -c "'$TOOLCHAIN/bin/python3' -m compileall -q -j 0 \"\$('$TOOLCHAIN/bin/python3' -I -c 'import sysconfig; print(sysconfig.get_paths()[\"stdlib\"])')\" > /dev/null || true"

say "Installing Pi, srt and Pi packages from package-lock.json (scripts disabled)"
# npm ci only when the lock differs from the one installed last time.
if [ "$DRY" -eq 1 ] || ! cmp -s "$SHARE/toolchain/package-lock.json" "$TOOLCHAIN/package-lock.json" ||
  [ ! -f "$TOOLCHAIN/node_modules/.package-lock.json" ]; then
  run cp "$SHARE/toolchain/package.json" "$SHARE/toolchain/package-lock.json" "$TOOLCHAIN/"
  run sh -c "cd '$TOOLCHAIN' && PATH='$TOOLCHAIN/bin:/usr/bin:/bin' npm_config_cache='$PIDE_HOME/cache/npm' npm ci --ignore-scripts --no-audit --no-fund --loglevel=error"
  changed "$TOOLCHAIN/node_modules"
fi

# ---------------------------------------------------------------------------
say "Writing Pi configuration to $AGENT"
# pide's own extensions (audit log, key scrub) load last, from the share copy.
packages_json="$({
  for p in $NPM_PACKAGES; do printf '%s\n' "$TOOLCHAIN/node_modules/$p"; done
  printf '%s\n' "$SHARE/extensions"
} | jq -R . | jq -s .)"
jq . <<< "$CONFIG_JSON" | write_file "$CONFIG_FILE" 0644
jq -n --argjson packages "$packages_json" --arg provider "$ACTIVE" --arg model "$ACTIVE_MODEL" --arg skills "$SHARE/skills" '{
  packages: $packages,
  skills: [$skills],
  defaultProvider: $provider,
  defaultModel: $model,
  defaultProjectTrust: "never"
}' | write_file "$AGENT/settings.json" 0644
config_models_json <<< "$CONFIG_JSON" | write_file "$AGENT/models.json" 0644
# Files of installs before pide.json; their content is now in it.
for f in model-hosts providers; do
  if [ -e "$AGENT/$f" ]; then
    run rm -f "$AGENT/$f"
    changed "$AGENT/$f (removed)"
  fi
done
write_file "$AGENT/extensions/pi-permission-system/config.json" 0644 < "$REPO/config/permissions/config.json"
write_file "$PIDE_HOME/config/cortexkit/aft.jsonc" 0644 < "$REPO/config/aft/aft.jsonc"

# ---------------------------------------------------------------------------
say "Linking $LINK_DIR/pide"
# Remember the directories created here, so uninstall removes exactly those.
created_dirs="[]"
if [ -f "$PIDE_HOME/install-manifest.json" ]; then
  created_dirs="$(jq -c '.createdDirs // []' "$PIDE_HOME/install-manifest.json")"
fi
for d in "$LINK_DIR" "$(dirname "$LINK_DIR")"; do
  [ -d "$d" ] || created_dirs="$(jq -c --arg d "$d" '. + [$d] | unique | sort_by(length) | reverse' <<< "$created_dirs")"
done
run mkdir -p "$LINK_DIR"
if [ "$(readlink "$LINK_DIR/pide" 2> /dev/null)" != "$SHARE/bin/pide" ]; then
  run ln -sfn "$SHARE/bin/pide" "$LINK_DIR/pide"
  changed "$LINK_DIR/pide"
fi
providers_json="$(config_providers <<< "$CONFIG_JSON" | jq -R . | jq -s .)"
jq -n --argjson dirs "$created_dirs" --arg link "$LINK_DIR/pide" --argjson providers "$providers_json" \
  '{createdDirs: $dirs, links: [$link],
    keychainServices: (["runpod", "anthropic", "openai"] + $providers | unique | map("pide." + .))}' |
  write_file "$PIDE_HOME/install-manifest.json" 0644
case ":$PATH:" in
  *":$LINK_DIR:"*) ;;
  *) warn "$LINK_DIR is not in PATH; add to your shell rc: export PATH=\"\$HOME/.local/bin:\$PATH\"" ;;
esac

# ---------------------------------------------------------------------------
key_status="present"
if ! security find-generic-password -s "pide.$ACTIVE" > /dev/null 2>&1; then
  key_status="missing"
  if interactive && [ "$DRY" -eq 0 ]; then
    say "Store the $ACTIVE API key in the Keychain (input is hidden)"
    # -w as the last option makes security prompt for the value itself, so
    # the key never appears in argv or shell history.
    if security add-generic-password -s "pide.$ACTIVE" -a pide -l "pide $ACTIVE API key" -U -w; then
      key_status="stored"
    fi
  fi
fi

say "Summary"
if [ "$DRY" -eq 0 ]; then
  echo "    $(wc -l < "$CHANGE_LOG" | tr -d ' ') changes"
  cat "$CHANGE_LOG"
fi
cat << EOF
    pide home:    $PIDE_HOME
    launcher:     $LINK_DIR/pide
    config:       $CONFIG_FILE  (pide config; pide provider add|use)
    model:        $ACTIVE / $ACTIVE_MODEL at $ACTIVE_URL
    API key:      $key_status in Keychain (item pide.$ACTIVE)
EOF
if [ "$key_status" = missing ]; then
  echo "    add it later: pide keys set $ACTIVE"
fi
echo "    check:        pide doctor"
echo "    next:         cd <project> && pide"
[ "$DRY" -eq 1 ] && say "Dry run finished: nothing was changed"
exit 0
